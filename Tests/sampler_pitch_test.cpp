// I31 melodic sampler: a sound recorded at A4 (440 Hz, 32 kHz) plays on other keys within ±5 cents
// through the kernel's sampled-instrument path (resampling by the key's distance from the root).
// 58: the same through an LGS2 bank in every velocity layer, and a zone with partials f, 2f, 3f
// (a handpan field) played a semitone either side keeps each partial within ±5 cents.
#include "GrillaKernel.h"
#include <array>
#include <cassert>
#include <cmath>
#include <complex>
#include <cstdio>
#include <vector>

namespace {
constexpr double Pi=3.14159265358979323846;
/// Frequency from interpolated upward zero crossings.
double frequency(const std::vector<float>&v,int from,int count,double rate){
    double first=-1,last=-1;int crossings=0;
    for(int i=from+1;i<from+count;i++)if(v[size_t(i-1)]<0&&v[size_t(i)]>=0){
        const double t=i-1+v[size_t(i-1)]/(v[size_t(i-1)]-v[size_t(i)]);
        if(first<0){first=t;}
        last=t;crossings++;
    }
    return crossings>1?(crossings-1)*rate/(last-first):0;
}
std::vector<float> render(LGSampleBank*bank,int pitch,int velocity=100){
    auto*k=lg_create(48000);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,3,0,9}}};
    const LGNote note={0,1920,pitch,velocity,0,-1,3};
    assert(lg_submit_project_samples(k,&note,1,120,0,3840,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    lg_play(k,1);
    std::vector<float> l(48000),r(48000);for(int pos=0;pos<48000;pos+=512)lg_render(k,l.data()+pos,r.data()+pos,std::min(512,48000-pos));
    lg_destroy(k);
    return l;
}
double played(LGSampleBank*bank,int pitch,int velocity=100){return frequency(render(bank,pitch,velocity),4800,24000,48000);}
/// The strongest frequency within ±40 cents of `expected` (Hann-windowed DTFT, 0.05-cent steps).
double partial(const std::vector<float>&v,int from,int count,double expected){
    std::vector<double> window(static_cast<size_t>(count));for(int i=0;i<count;i++)window[size_t(i)]=0.5-0.5*std::cos(2*Pi*i/count);
    const auto magnitude=[&](double f){std::complex<double> sum=0,phasor=1;const auto step=std::polar(1.0,-2*Pi*f/48000);for(int i=0;i<count;i++){sum+=double(v[size_t(from+i)])*window[size_t(i)]*phasor;phasor*=step;}return std::abs(sum);};
    double best=0,at=0;
    for(double c=-40;c<=40;c+=1){const double m=magnitude(expected*std::pow(2.0,c/1200));if(m>best){best=m;at=c;}}
    const double centre=at;
    for(double c=centre-1;c<=centre+1;c+=0.05){const double m=magnitude(expected*std::pow(2.0,c/1200));if(m>best){best=m;at=c;}}
    return expected*std::pow(2.0,at/1200);
}
}

int main(){
    std::vector<int16_t> pcm(64000);
    for(size_t i=0;i<pcm.size();i++)pcm[i]=int16_t(16000*std::sin(2*Pi*440*double(i)/32000));
    const LGSampleZone zone={69,0,int(pcm.size()),0};
    auto*bank=lg_sample_create_with_release(32000,&zone,1,pcm.data(),int(pcm.size()),1);
    assert(bank);
    for(int pitch:{45,57,62,69,76,81,93}){
        const double expected=440*std::pow(2,(pitch-69)/12.0),measured=played(bank,pitch);
        const double cents=1200*std::log2(measured/expected);
        assert(std::abs(cents)<5);
    }
    lg_sample_release(bank);

    // 58 · LGS2: the same A4 recording as three velocity layers; every layer plays in tune.
    std::vector<int16_t> layered(pcm.size()*3);for(size_t i=0;i<layered.size();i++)layered[i]=int16_t(double(pcm[i%pcm.size()])*(0.4+0.3*double(i/pcm.size())));
    const int frames=int(pcm.size());
    const std::array<LGSampleZone2,3> zones2{{{69,60,0,0,frames,0},{69,104,0,frames,frames,0},{69,127,0,2*frames,frames,0}}};
    auto*v2=lg_sample_create_v2(32000,zones2.data(),3,layered.data(),int(layered.size()),1);
    assert(v2);
    double worst=0;
    for(int velocity:{40,90,120})for(int pitch:{45,57,62,69,76,81,93}){
        const double expected=440*std::pow(2,(pitch-69)/12.0),cents=1200*std::log2(played(v2,pitch,velocity)/expected);
        worst=std::max(worst,std::abs(cents));assert(std::abs(cents)<5);
    }
    lg_sample_release(v2);

    // 58 · A handpan-like zone: partials f, 2f, 3f recorded at C4 (LGS1 ringing out). Played a
    // semitone below and above, each partial lands within ±5 cents of its target.
    std::vector<int16_t> field(96000);const double c4=440*std::pow(2.0,-9/12.0);
    for(size_t i=0;i<field.size();i++){const double t=double(i)/32000;field[i]=int16_t(9000*(std::sin(2*Pi*c4*t)*std::exp(-t/2)+0.6*std::sin(2*Pi*2*c4*t)*std::exp(-t/1.2)+0.4*std::sin(2*Pi*3*c4*t)*std::exp(-t/0.7)));}
    const LGSampleZone fieldZone={60,0,int(field.size()),0};
    auto*handpan=lg_sample_create_with_release(32000,&fieldZone,1,field.data(),int(field.size()),1);
    assert(handpan);
    double partialWorst=0;
    for(int pitch:{59,61}){
        const auto played=render(handpan,pitch,90);const double f=440*std::pow(2.0,(pitch-69)/12.0);
        for(int h=1;h<=3;h++){
            const double measured=partial(played,4800,24000,f*h),cents=1200*std::log2(measured/(f*h));
            partialWorst=std::max(partialWorst,std::abs(cents));assert(std::abs(cents)<5);
            // The search really measures: asked 12 cents high, it finds the partial 12 cents low.
            const double off=f*h*std::pow(2.0,12/1200.0);assert(std::abs(1200*std::log2(partial(played,4800,24000,off)/off)+12)<0.2);
        }
    }
    lg_sample_release(handpan);
    std::printf("Sampler pitch: a 440 Hz sound plays A2…A6 within ±5 cents (LGS2 layers within %.2f); a field shifted a semitone keeps f, 2f, 3f within %.2f cents\n",worst,partialWorst);
}
