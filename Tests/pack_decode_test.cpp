// 59 · Pack install (GrillaPack.h): FLAC + zone JSON → .lgs3 with the exact pcmSha256 of the
// zones (table order, the decoder seeking where the table and the stream differ), the cache's PCM
// equal to the source sample for sample, 4 KiB-aligned zones, 200 ms heads for zones over 1 s
// (short and looped zones whole); a loaded cache plays exactly like the same bank built in memory;
// stereo and Hermite come through; the PCM writer appends in chunks and refuses what does not fit;
// damaged caches and bad inputs are refused and leave no file behind.
#include "GrillaKernel.h"
#include "GrillaPack.h"
#include "GrillaStream.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <fstream>
#include <iterator>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

namespace {
const std::string Fixtures="Tests/Fixtures/pack_decode/";
constexpr int Increments[4]={137,177,91,231};
// The fixture PCM (make_fixture.py): a triangle per zone and channel plus a sparse LCG step.
std::vector<int16_t> zonePCM(int zone,int frames,int channels){
    std::vector<uint32_t> states;for(int c=0;c<channels;c++)states.push_back(uint32_t(12345+zone*1000+c));
    std::vector<int16_t> out;out.reserve(size_t(frames)*size_t(channels));
    for(int n=0;n<frames;n++)for(int c=0;c<channels;c++){
        const uint32_t phase=uint32_t(int64_t(n)*(Increments[zone]+c*9))&0xFFFFu;
        const int u=int(phase<32768?phase:65535-phase);
        const int value=((u*9)>>4)-9216;
        states[size_t(c)]=uint32_t((uint64_t(states[size_t(c)])*1103515245ull+12345ull)&0x7FFFFFFFull);
        out.push_back(int16_t(value+(((states[size_t(c)]>>16)&255)==0?1:0)));
    }
    return out;
}
struct FixtureZone {int pitch,top,kind,frames,pcm,loopStart,loopEnd;float tune,gain;};
// The mono table in table order (the release zone comes before the note it follows in the stream).
const std::vector<FixtureZone> MonoZones={{60,127,0,9600,0,0,0,0,0},{64,127,1,14400,2,0,0,0,-3},{64,127,0,52800,1,0,0,4.5f,0},{72,127,0,30000,3,8000,26000,0,0}};
std::string text(const std::string &path){std::ifstream f(path,std::ios::binary);return std::string(std::istreambuf_iterator<char>(f),{});}
std::string field(const std::string &json,const std::string &key){
    const auto at=json.find("\""+key+"\": \"");assert(at!=std::string::npos);
    const auto start=at+key.size()+5;return json.substr(start,json.find('"',start)-start);
}
std::string sha(const std::vector<int16_t> &pcm){
    std::vector<uint8_t> bytes(pcm.size()*2);
    for(size_t i=0;i<pcm.size();i++){bytes[2*i]=uint8_t(uint16_t(pcm[i])&255);bytes[2*i+1]=uint8_t(uint16_t(pcm[i])>>8);}
    char hex[65];assert(lg_sha256(bytes.data(),int32_t(bytes.size()),hex)==1);return hex;
}
bool exists(const std::string &path){struct stat st{};return stat(path.c_str(),&st)==0;}
int64_t size(const std::string &path){struct stat st{};assert(stat(path.c_str(),&st)==0);return int64_t(st.st_size);}
int entries(const std::string &folder){
    int n=0;DIR *d=opendir(folder.c_str());assert(d);
    while(auto *e=readdir(d))if(std::strcmp(e->d_name,".")&&std::strcmp(e->d_name,".."))n++;
    closedir(d);return n;
}
std::vector<uint8_t> bytes(const std::string &path){std::ifstream f(path,std::ios::binary);return std::vector<uint8_t>(std::istreambuf_iterator<char>(f),{});}
void save(const std::string &path,const std::vector<uint8_t> &data){std::ofstream f(path,std::ios::binary|std::ios::trunc);f.write(reinterpret_cast<const char*>(data.data()),std::streamsize(data.size()));}
int32_t get32(const std::vector<uint8_t> &b,size_t at){return int32_t(uint32_t(b[at])|uint32_t(b[at+1])<<8|uint32_t(b[at+2])<<16|uint32_t(b[at+3])<<24);}
int64_t get64(const std::vector<uint8_t> &b,size_t at){return int64_t(uint64_t(uint32_t(get32(b,at)))|uint64_t(uint32_t(get32(b,at+4)))<<32);}

std::vector<float> render(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames){
    auto *k=lg_create(48000);assert(k);
    assert(lg_stream_config(k,48,32768,8192)==1&&lg_stream_start(k,0)==1);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=512)lg_render(k,l.data()+pos,r.data()+pos,std::min(512,frames-pos));
    LGStreamStats stats{};assert(lg_stream_stats(k,&stats)==1&&stats.underruns==0);
    lg_destroy(k);return l;
}
}

int main(){
    char folderTemplate[]="/tmp/grilla-pack-XXXXXX";
    const char *made=mkdtemp(folderTemplate);assert(made);
    const std::string folder=std::string(made)+"/";
    char hex[65];

    // FLAC → .lgs3: the exact pcmSha256 of the zones in table order.
    const std::string mono=folder+"mono.lgs3";
    const auto monoJSON=text(Fixtures+"mono.json");
    assert(lg_pack_decode((Fixtures+"mono.flac").c_str(),(Fixtures+"mono.json").c_str(),mono.c_str(),200,hex)==1);
    std::vector<int16_t> expected;for(const auto &z:MonoZones){const auto p=zonePCM(z.pcm,z.frames,1);expected.insert(expected.end(),p.begin(),p.end());}
    assert(field(monoJSON,"pcmSha256")==hex&&sha(expected)==hex);
    assert(entries(folder)==1);                                                        // no temporary left

    // The launch check and the layout: 4 KiB-aligned zones, heads of 200 ms for zones over 1 s.
    LGPackInfo info{};
    assert(lg_pack_check(mono.c_str(),&info)==1);
    assert(info.version==1&&info.rate==48000&&info.channels==1&&info.zoneCount==4&&info.headFrames==9600&&info.pcmFrames==106800&&info.fileBytes==size(mono));
    assert((info.flags&LG_V3_STREAMED)&&!(info.flags&LG_V3_STEREO));
    {
        const auto file=bytes(mono);
        const int resident[4]={9600,14400,9600,30000};int offset=0;
        for(int z=0;z<4;z++){
            const size_t e=64+64*size_t(z);
            assert(get32(file,e)==MonoZones[size_t(z)].pitch&&get32(file,e+12)==MonoZones[size_t(z)].kind&&get32(file,e+20)==MonoZones[size_t(z)].frames);
            assert(get32(file,e+24)==resident[z]&&get32(file,e+16)==offset);offset+=resident[z];
            const int64_t at=get64(file,e+44);assert(at%4096==0);
            const auto source=zonePCM(MonoZones[size_t(z)].pcm,MonoZones[size_t(z)].frames,1);
            for(int i=0;i<MonoZones[size_t(z)].frames;i++){const int16_t s=int16_t(uint16_t(file[size_t(at)+2*size_t(i)])|uint16_t(file[size_t(at)+2*size_t(i)+1])<<8);assert(s==source[size_t(i)]);}
        }
    }

    // A loaded cache plays exactly like the bank built in memory (resident) from the same PCM:
    // the streamed note past its head, its release at note-off, the loop.
    {
        LGSampleBank *loaded=lg_pack_load(mono.c_str(),0);assert(loaded);
        assert(lg_sample_bytes(loaded)>=int64_t(9600+14400+9600+30000)*2&&lg_sample_bytes(loaded)<int64_t(106800)*2);
        std::vector<LGSampleZone3> zones;int32_t total=0;
        for(const auto &z:MonoZones){LGSampleZone3 x{};x.pitch=z.pitch;x.velocityTop=z.top;x.kind=z.kind;x.offset=total;x.frames=z.frames;x.residentFrames=z.frames;
            x.loopStart=z.loopStart;x.loopEnd=z.loopEnd;x.tuneCents=z.tune;x.gainDB=z.gain;zones.push_back(x);total+=z.frames;}
        int16_t *pcm=nullptr;LGSampleBank *memory=lg_sample_alloc_v3(48000,zones.data(),4,total,0,&pcm);assert(memory);
        std::copy(expected.begin(),expected.end(),pcm);assert(lg_sample_seal(memory)==1);
        const std::vector<LGNote> notes={{0,1800,64,100,0,-1,0},{960,2400,72,90,0,-1,0},{1920,480,60,110,0,-1,0}};
        const int frames=48000*3;
        const auto a=render(loaded,notes,frames),b=render(memory,notes,frames);
        assert(std::memcmp(a.data(),b.data(),a.size()*sizeof(float))==0);
        double energy=0;for(float x:a)energy+=double(x)*x;assert(energy>1);
        lg_sample_release(loaded);lg_sample_release(memory);
        assert(lg_pack_load(mono.c_str(),LG_V3_STREAMED)==nullptr);                    // only HERMITE / KIT may be added
    }

    // Stereo (22.05 kHz, "kind" as text, "velocityTop", "hermite": true).
    {
        const std::string stereo=folder+"stereo.lgs3";
        assert(lg_pack_decode((Fixtures+"stereo.flac").c_str(),(Fixtures+"stereo.json").c_str(),stereo.c_str(),200,hex)==1);
        auto p0=zonePCM(0,8820,2);const auto p1=zonePCM(1,23153,2);p0.insert(p0.end(),p1.begin(),p1.end());
        assert(field(text(Fixtures+"stereo.json"),"pcmSha256")==hex&&sha(p0)==hex);
        assert(lg_pack_check(stereo.c_str(),&info)==1&&info.channels==2&&info.rate==22050&&info.headFrames==4410);
        assert((info.flags&LG_V3_STEREO)&&(info.flags&LG_V3_HERMITE)&&(info.flags&LG_V3_STREAMED));
        LGSampleBank *bank=lg_pack_load(stereo.c_str(),0);assert(bank);
        assert(lg_sample_bytes(bank)>=int64_t(8820+4410)*4);
        lg_sample_release(bank);
    }

    // The PCM writer: chunked zones, refusals, and the same cache as the decoder.
    {
        const std::string written=folder+"written.lgs3";
        LGPackWriter *w=lg_pack_write_begin(written.c_str(),48000,1,4,200,0);assert(w);
        size_t at=0;
        for(const auto &z:MonoZones){
            LGSampleZone3 x{};x.pitch=z.pitch;x.velocityTop=z.top;x.kind=z.kind;x.frames=z.frames;x.loopStart=z.loopStart;x.loopEnd=z.loopEnd;x.tuneCents=z.tune;x.gainDB=z.gain;
            const int first=std::min(z.frames,1000);
            assert(lg_pack_write_zone(w,&x,expected.data()+at,first,1)==1);
            for(int done=first;done<z.frames;){const int n=std::min(4096,z.frames-done);assert(lg_pack_write_zone(w,nullptr,expected.data()+at+size_t(done),n,1)==1);done+=n;}
            at+=size_t(z.frames);
        }
        assert(lg_pack_write_zone(w,nullptr,expected.data(),1,1)==0);              // past the zone's end
        assert(lg_pack_write_end(w,hex)==1&&sha(expected)==hex);
        assert(bytes(written)==bytes(mono));
        // A short zone, a wrong channel count, a zone too many, an unfinished table.
        w=lg_pack_write_begin((folder+"bad.lgs3").c_str(),48000,1,2,200,0);assert(w);
        LGSampleZone3 x{};x.pitch=60;x.velocityTop=127;x.frames=4800;
        assert(lg_pack_write_zone(w,&x,expected.data(),4800,2)==0);
        assert(lg_pack_write_zone(w,&x,expected.data(),100,1)==1);
        x.pitch=61;assert(lg_pack_write_zone(w,&x,expected.data(),100,1)==0);      // the previous zone is short
        assert(lg_pack_write_zone(w,nullptr,expected.data(),4700,1)==1);
        assert(lg_pack_write_zone(w,&x,expected.data(),4800,1)==1);
        x.pitch=62;assert(lg_pack_write_zone(w,&x,expected.data(),4800,1)==0);     // a zone too many
        lg_pack_write_cancel(w);
        assert(!exists(folder+"bad.lgs3"));
        w=lg_pack_write_begin((folder+"bad.lgs3").c_str(),48000,1,2,200,0);
        x.pitch=60;assert(lg_pack_write_zone(w,&x,expected.data(),4800,1)==1);
        assert(lg_pack_write_end(w,hex)==0&&hex[0]==0&&!exists(folder+"bad.lgs3"));  // one zone of two
        w=lg_pack_write_begin((folder+"bad.lgs3").c_str(),48000,1,2,200,0);
        x.pitch=61;assert(lg_pack_write_zone(w,&x,expected.data(),4800,1)==1);
        x.pitch=60;assert(lg_pack_write_zone(w,&x,expected.data(),4800,1)==1);
        assert(lg_pack_write_end(w,hex)==0&&!exists(folder+"bad.lgs3"));           // out of order
        x.pitch=16;w=lg_pack_write_begin((folder+"bad.lgs3").c_str(),48000,1,1,200,LG_V3_KIT);
        assert(lg_pack_write_zone(w,&x,expected.data(),4800,1)==0);lg_pack_write_cancel(w);
        assert(lg_pack_write_begin((folder+"bad.lgs3").c_str(),7999,1,1,200,0)==nullptr);
        assert(lg_pack_write_begin((folder+"bad.lgs3").c_str(),48000,3,1,200,0)==nullptr);
        assert(lg_pack_write_begin((folder+"bad.lgs3").c_str(),48000,1,0,200,0)==nullptr);
        assert(lg_pack_write_begin((folder+"missing/x.lgs3").c_str(),48000,1,1,200,0)==nullptr);
        lg_pack_write_cancel(nullptr);assert(lg_pack_write_end(nullptr,hex)==0);
        assert(entries(folder)==3);                                                // mono, stereo, written
        unlink(written.c_str());
    }

    // Damaged caches are refused by the check and by the loader.
    {
        const auto good=bytes(mono);
        const std::string damaged=folder+"damaged.lgs3";
        auto data=good;data.resize(data.size()-1);save(damaged,data);
        assert(lg_pack_check(damaged.c_str(),&info)==0&&lg_pack_load(damaged.c_str(),0)==nullptr);
        data=good;data.push_back(0);save(damaged,data);assert(lg_pack_check(damaged.c_str(),&info)==0);
        data=good;data[0]='X';save(damaged,data);assert(lg_pack_check(damaged.c_str(),&info)==0);
        data=good;data[64+20]^=1;save(damaged,data);assert(lg_pack_check(damaged.c_str(),&info)==0);   // a table byte
        data=good;data[8]^=1;save(damaged,data);assert(lg_pack_check(damaged.c_str(),&info)==0);       // the rate
        save(damaged,{});assert(lg_pack_check(damaged.c_str(),&info)==0);
        assert(lg_pack_check((folder+"none.lgs3").c_str(),&info)==0&&lg_pack_load((folder+"none.lgs3").c_str(),0)==nullptr);
        assert(lg_pack_check(mono.c_str(),nullptr)==0&&lg_pack_check(nullptr,&info)==0);
        unlink(damaged.c_str());
    }

    // Bad inputs to the decoder leave no file.
    {
        const std::string out=folder+"out.lgs3";
        const auto refused=[&](const std::string &flac,const std::string &json){return lg_pack_decode(flac.c_str(),json.c_str(),out.c_str(),200,hex)==0&&hex[0]==0&&!exists(out);};
        assert(refused(Fixtures+"none.flac",Fixtures+"mono.json"));
        assert(refused(Fixtures+"mono.flac",Fixtures+"none.json"));
        assert(refused(Fixtures+"mono.json",Fixtures+"mono.json"));                // not a FLAC
        assert(refused(Fixtures+"stereo.flac",Fixtures+"mono.json"));             // rate and channels differ
        const auto write=[&](const std::string &name,const std::string &content){std::ofstream f(folder+name);f<<content;return folder+name;};
        assert(refused(Fixtures+"mono.flac",write("broken.json","{\"zones\": [")));
        assert(refused(Fixtures+"mono.flac",write("empty.json","{\"zones\": []}")));
        assert(refused(Fixtures+"mono.flac",write("past.json","{\"zones\": [{\"pitch\": 60, \"top\": 127, \"start\": 100000, \"frames\": 9600}]}")));
        assert(refused(Fixtures+"mono.flac",write("kind.json","{\"zones\": [{\"pitch\": 60, \"top\": 127, \"kind\": \"pedal\", \"start\": 0, \"frames\": 9600}]}")));
        assert(refused(Fixtures+"mono.flac",write("rate.json","{\"rate\": 44100, \"zones\": [{\"pitch\": 60, \"top\": 127, \"start\": 0, \"frames\": 9600}]}")));
        assert(lg_pack_decode(nullptr,(Fixtures+"mono.json").c_str(),out.c_str(),200,hex)==0);
        // A minimal manifest decodes: one zone, defaults for everything else.
        assert(lg_pack_decode((Fixtures+"mono.flac").c_str(),write("one.json","{\"zones\":[{\"pitch\":60,\"top\":127,\"start\":0,\"frames\":9600}]}").c_str(),out.c_str(),200,hex)==1);
        assert(sha(zonePCM(0,9600,1))==hex);
        // The library's tables (group B): numeric "flags" (2 Hermite; 16 stereo is decided by the
        // FLAC), "offset" for the start, tuneCents as low as −1200.
        assert(lg_pack_decode((Fixtures+"mono.flac").c_str(),write("lib.json","{\"flags\": 18, \"kind\": \"melodic\", \"zones\":[{\"pitch\":60,\"velocityTop\":127,\"variant\":0,\"kind\":0,\"offset\":0,\"frames\":9600,\"loopStart\":0,\"loopEnd\":0,\"tuneCents\":-1200.0,\"gainDB\":1.11}]}").c_str(),out.c_str(),200,hex)==1);
        assert(lg_pack_check(out.c_str(),&info)==1&&(info.flags&LG_V3_HERMITE)&&!(info.flags&LG_V3_STEREO));
        unlink(out.c_str());
        assert(refused(Fixtures+"mono.flac",write("bits.json","{\"flags\": 64, \"zones\":[{\"pitch\":60,\"top\":127,\"start\":0,\"frames\":9600}]}")));
        assert(refused(Fixtures+"mono.flac",write("half.json","{\"flags\": 2.5, \"zones\":[{\"pitch\":60,\"top\":127,\"start\":0,\"frames\":9600}]}")));
        assert(refused(Fixtures+"mono.flac",write("tune.json","{\"zones\":[{\"pitch\":60,\"top\":127,\"start\":0,\"frames\":9600,\"tuneCents\":-2401}]}")));
        for(const char *name:{"lib.json","bits.json","half.json","tune.json"})unlink((folder+name).c_str());
        for(const char *name:{"broken.json","empty.json","past.json","kind.json","rate.json","one.json","out.lgs3"})unlink((folder+name).c_str());
    }
    unlink(mono.c_str());unlink((folder+"stereo.lgs3").c_str());
    assert(entries(folder)==0);rmdir(made);
    std::printf("pack_decode: FLAC → .lgs3 with the exact pcmSha256 (mono 48 kHz with a seek, stereo 22.05 kHz); PCM equal sample for sample; zones 4 KiB aligned, 200 ms heads over 1 s; a loaded cache plays like the bank in memory; the writer chunks and refuses bad tables; damaged caches and bad inputs refused, nothing left behind\n");
}
