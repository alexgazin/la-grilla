#!/usr/bin/env python3
"""Release checks for the bilingual catalog, contrast tokens and opaque app icon."""
import json,pathlib,re,struct
root=pathlib.Path(__file__).resolve().parents[1]
pattern=re.compile(r'^\s*("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");\s*$',re.M)
catalogs={}
for language in ('en','ru'):
    source=(root/f'Resources/{language}.lproj/Localizable.strings').read_text()
    entries=[(json.loads(k),json.loads(v)) for k,v in pattern.findall(source)]
    assert len(dict(entries))==len(entries),f'Duplicate {language} keys'
    catalogs[language]=dict(entries)
assert catalogs['en'].keys()==catalogs['ru'].keys()
placeholder=re.compile(r'%(?:\d+\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(?:ll|l)?[diuoxXfFeEgGaAcsp@%]')
# 60: each feature has its own table (Vocal, Latency, …, Voice) while Localizable.strings stays frozen; their keys
# count as translated too, after the same EN = RU and placeholder checks.
for table in sorted(p.name for p in (root/'Resources/en.lproj').glob('*.strings') if p.name not in ('Localizable.strings','InfoPlist.strings')):
    tables={}
    for language in ('en','ru'):
        entries=[(json.loads(k),json.loads(v)) for k,v in pattern.findall((root/f'Resources/{language}.lproj/{table}').read_text())]
        assert len(dict(entries))==len(entries),f'Duplicate {language} keys in {table}'
        tables[language]=dict(entries)
    assert tables['en'].keys()==tables['ru'].keys(),f'{table}: EN and RU keys differ'
    for key,value in tables['ru'].items():
        assert placeholder.findall(key)==placeholder.findall(value),f'Changed formatting in {table}: {key}'
    for language in ('en','ru'):
        for key,value in tables[language].items():catalogs[language].setdefault(key,value)
for key,value in catalogs['ru'].items():
    assert placeholder.findall(key)==placeholder.findall(value),f'Changed formatting: {key}'
# 60 · Feature tables (Localizable.strings is frozen): each one has RU and EN with the same keys, no
# duplicates, and Russian keeps every format of its key. Their keys are checked against code by each group's tests.
for table in ('Vocal','VocalTools','Voice','Latency','WholeSong','Players','Loops','Stems','Room','Plugins','Tablet','Master','Safety','Access','AI','Transport','BackingTrack','Studio','Tape'):
    paths={language:root/f'Resources/{language}.lproj/{table}.strings' for language in ('en','ru')}
    if not any(path.exists() for path in paths.values()):continue
    assert all(path.exists() for path in paths.values()),f'{table}.strings needs both RU and EN'
    tables={}
    for language,path in paths.items():
        entries=[(json.loads(k),json.loads(v)) for k,v in pattern.findall(path.read_text())]
        assert len(dict(entries))==len(entries),f'Duplicate {language} keys in {table}.strings'
        tables[language]=dict(entries)
    assert tables['en'].keys()==tables['ru'].keys(),f'{table}.strings: RU and EN differ in '+repr(sorted(tables['en'].keys()^tables['ru'].keys())[:8])
    for key,value in tables['ru'].items():
        assert sorted(placeholder.findall(key))==sorted(placeholder.findall(value)),f'Changed formatting in {table}.strings: {key}'
    plurals=[(root/f'Resources/{language}.lproj/{table}.stringsdict').exists() for language in ('en','ru')]
    assert all(plurals) or not any(plurals),f'{table}.stringsdict needs both RU and EN'
literal=r'"((?:[^"\\]|\\.)*)"'
ui_names=r'Text|Button|Label|Section|Toggle|Picker|Stepper|Slider|TextField|LabeledContent|ProgressView|Menu|DisclosureGroup|navigationTitle|accessibilityLabel|accessibilityValue|accessibilityHint|ContentUnavailableView'
ui=re.compile(r'(?:'+ui_names+r')\(\s*'+literal+r'|(?:SmallHeading|StudioSegments)\((?:text|title):\s*'+literal)
units={'BPM','Hz','ms','s','dB','CC','v'}
def swift_string(source,start):
    """Read a literal and its balanced interpolations, including nested strings."""
    assert source[start]=='"'
    delimiter='"""' if source.startswith('"""',start) else '"'
    position=start+len(delimiter);parts=[''];expressions=[]
    while position<len(source):
        if source.startswith(delimiter,position):
            decoded=[json.loads('"'+part.replace('\n','\\n').replace('\r','\\r')+'"') for part in parts]
            return decoded,expressions,position+len(delimiter)
        if source.startswith('\\(',position):
            begin=position+2;position=begin;depth=1
            while position<len(source) and depth:
                if source[position]=='"':
                    _,_,position=swift_string(source,position);continue
                if source[position]=='(':depth+=1
                elif source[position]==')':depth-=1
                position+=1
            assert depth==0,'Unbalanced Swift interpolation'
            expressions.append(source[begin:position-1]);parts.append('');continue
        if source[position]=='\\' and position+1<len(source):
            parts[-1]+=source[position:position+2];position+=2
        else:parts[-1]+=source[position];position+=1
    raise AssertionError('Unterminated Swift string')
def needs_translation(parts):
    words=set(re.findall(r'[A-Za-zА-Яа-я]+',''.join(parts)))
    return bool(words-units)
def interpolated_catalog_key(parts,expressions,catalog):
    pattern=re.escape(parts[0])
    for expression,tail in zip(expressions,parts[1:]):
        specified=re.search(r'\bspecifier\s*:\s*"([^"\\]+)"',expression)
        # Default interpolation does not inherit the precision of a catalog's
        # %.1f key. Require explicit specifier agreement for formatted values.
        pattern+=(re.escape(specified[1]) if specified else r'%(?:lld|ld|d|@|lf|f)')+re.escape(tail)
    return any(re.fullmatch(pattern,key) for key in catalog)
def expression_arguments(value):
    # Only top-level commas separate call arguments. A conditional key can use
    # nested calls, collections or closures containing their own commas.
    start=depth=0;quoted=escaped=False
    for position,char in enumerate(value):
        if quoted:
            if escaped:escaped=False
            elif char=='\\':escaped=True
            elif char=='"':quoted=False
        elif char=='"':quoted=True
        elif char in '([{':depth+=1
        elif char in ')]}':depth-=1
        elif char==',' and depth==0:
            yield value[start:position].strip();start=position+1
    yield value[start:].strip()
def localized_expressions(source,ui_source=True):
    # Ternary keys and badge text are not the first literal of Text(...).
    # Read balanced arguments, ignoring parentheses inside Swift string literals.
    expressions=r'(NSLocalizedString|LocalizedStringKey|CapsuleLabel|IconButton)' if ui_source else r'(NSLocalizedString)'
    for match in re.finditer(expressions+r'\(',source):
        start=position=match.end();depth=1;quoted=escaped=False
        while position<len(source) and depth:
            char=source[position]
            if quoted:
                if escaped:escaped=False
                elif char=='\\':escaped=True
                elif char=='"':quoted=False
            elif char=='"':quoted=True
            elif char=='(':depth+=1
            elif char==')':depth-=1
            position+=1
        assert depth==0,'Unbalanced localized expression'
        arguments=list(expression_arguments(source[start:position-1]))
        if match[1]=='IconButton':
            value=next((argument for argument in arguments if argument.startswith('label:')),'')
        else:value=arguments[0] if arguments else ''
        # Table names, comments, fallback values and SF Symbol names are not
        # translation keys; inspect only the key/text/label argument above.
        for key in re.findall(literal,value):
            if match[1]=='LocalizedStringKey' and '\\(' in key:
                parts,expressions,_=swift_string('"'+key+'"',0)
                assert not expressions or not needs_translation(parts),'Runtime String interpolation loses localization metadata; use a direct localized literal: '+key
            yield key
missing=set()
# 61: the iPad shell (App/Tablet) is UI code too.
ui_paths=list((root/'App').glob('*.swift'))+list((root/'App/Tablet').glob('*.swift'))+list((root/'Features').glob('*.swift'))
runtime_paths=list((root/'AudioRuntime').glob('*.swift'))+list((root/'Packages/MusicDomain/Sources/MusicDomain').glob('*.swift'))
for path in ui_paths+runtime_paths:
    source=path.read_text()
    ui_source=path in ui_paths
    if ui_source:
        for size in re.findall(r'\.system\(size:\s*(\d+(?:\.\d+)?)(?=[,)])',source):
            assert float(size)>=11,f'iOS HIG minimum font size is 11 pt: {path.name} uses {size}'
        for call in re.finditer(r'(?:'+ui_names+r')\(\s*(?=")',source):
            parts,expressions,_=swift_string(source,call.end())
            if expressions and needs_translation(parts) and not interpolated_catalog_key(parts,expressions,catalogs['ru']):
                missing.add(path.name+': interpolated '+ '⟨value⟩'.join(parts))
    keys=([match[1] or match[2] for match in ui.finditer(source)] if ui_source else [])+list(localized_expressions(source,ui_source))
    for key in keys:
        if '\\(' in key or not re.search('[A-Za-zА-Яа-я]',placeholder.sub('',key)):continue
        key=json.loads('"'+key+'"')
        if key not in catalogs['ru']:missing.add(key)
assert not missing,'Missing localization keys: '+repr(sorted(missing))
# 58 · Liquid Glass (docs/plan/BUILD58_LIQUID_GLASS.md §2, §9). Glass is the floating control layer only:
# never on real-time screens or instruments, never Clear, never a custom sheet corner, at most six shapes a file,
# and a sheet on a partial detent shows the system glass instead of its own presentationBackground.
realtime={'JamView.swift','PerformView.swift','PadTouchSurface.swift','JamScaleSurface.swift','BeatMachineView.swift','PianoRollView.swift','MixerView.swift'}
glass_api=re.compile(r'glassEffect|GlassEffectContainer|\bGlass\.|\.glass\b|\.glassProminent\b|luzGlass|luzFloatingAction')
clear_glass=re.compile(r'Glass\.clear|\.glass\(\s*\.clear|glassEffect\(\s*\.clear')
partial_detent=re.compile(r'presentationDetents\(\s*\[[^\]]*(?:\.medium|\.height\(|\.fraction\()')
# Files groups B and C of 58-LG still migrate. Each entry is skipped while it still violates its rule;
# once it no longer does, the audit asks for the entry to be removed.
pending_glass=set()
glass_issues=[];still_pending=set()
for path in ui_paths:
    code=re.sub(r'//[^\n]*','',path.read_text())
    found=[]
    if path.name in realtime and glass_api.search(code):found.append(('realtime','no Liquid Glass on a real-time screen or instrument'))
    if 'presentationCornerRadius' in code:found.append(('presentationCornerRadius','presentationCornerRadius breaks concentric sheet corners'))
    if partial_detent.search(code) and 'presentationBackground(' in code:found.append(('presentationBackground','a partial-detent sheet shows system glass, not presentationBackground'))
    if clear_glass.search(code):found.append(('clear','Clear glass needs a media backdrop the app does not have'))
    shapes=len(re.findall(r'\bglassEffect\(|\bluzGlass\(',code))
    if shapes>6:found.append(('budget',f'{shapes} glass shapes; the budget is six a file'))
    for rule,message in found:
        if (path.name,rule) in pending_glass:still_pending.add((path.name,rule))
        else:glass_issues.append(f'{path.name}: {message}')
assert not glass_issues,'Liquid Glass rules: '+'; '.join(sorted(glass_issues))
for name,rule in sorted(pending_glass-still_pending):
    print(f'Notice: {name} now passes the {rule} rule; remove it from pending_glass in scripts/audit_presentation.py.')
# 84 · Two things iOS 26 does that neither the compiler nor a glance at the screen shows.
# A picture that fills its frame hides what is left over (clipped, clipShape), but that part still takes touches and lies over the
# neighbours: Voice to MIDI's own mode buttons did not answer a tap. Such a picture takes no touches at all. The square pictures in
# square frames leave nothing over.
square_pictures={('BeatMachineView.swift','Image(name).resizable().scaledToFill().accessibilityHidden(true)'),('BeatMachineView.swift','Image("genre-machine")'),
    ('MasterAssistView.swift','Image(art)'),('InstrumentBrowser.swift','Image(uiImage: image)'),('VoiceInputButton.swift','Image("speech-pack")'),
    ('SessionPlayersView.swift','Image(role.artwork)'),('VoiceSettingsView.swift','Image("speech-pack")')}
filled=re.compile(r'Image\([^\n]*(?:scaledToFill\(\)|contentMode:\s*\.fill\b)')
# A Slider reports the end of a drag before its last value, and then the start of another: what hangs on "the finger let go" gets the
# wrong value or never stops (SteadySlider.swift). Closing an Undo step twice does no harm; everything else belongs in a SteadySlider.
harmless=re.compile(r'\{\s*(?:_\s+in\s+session\.(?:mixerGesture|musicGesture)\s*=\s*false|onEditingChanged\(\$0\))\s*\}')
def balanced(source,start):
    """The end of the bracket that opens at start."""
    depth=0
    for index in range(start,len(source)):
        depth+=source[index] in '({[';depth-=source[index] in ')}]'
        if depth==0:return index+1
    return len(source)
def slider_ends(source):
    """For each plain Slider: its line and what it does when a drag begins or ends (None: nothing)."""
    for call in re.finditer(r'(?<![A-Za-z])Slider(?=\()',source):
        end=balanced(source,call.end())
        while trailing:=re.match(r'\s*(?:\w+\s*:\s*)?(?=\{)',source[end:]):end=balanced(source,end+trailing.end())
        text=source[call.end():end];closing=balanced(text,0)
        # Named, or the only closure after the brackets: that one takes a value, a label's does not.
        named=re.search(r'onEditingChanged\s*:\s*',text) or re.compile(r'\s*(?=\{\s*(?:\w+\s+in\b|[^{}]*\$0))').match(text,closing)
        action=None if not named else text[named.end():balanced(text,named.end())] if text[named.end()]=='{' else re.match(r'[\w.]+',text[named.end():])[0]
        yield source.count('\n',0,call.start())+1,action
touch_issues=[];pictures_used=set()
for path in ui_paths:
    lines=[re.sub(r'(?<!:)//.*','',line) for line in path.read_text().split('\n')]
    for number,line in enumerate(lines):
        if filled.search(line):
            known=[entry for entry in square_pictures if entry[0]==path.name and entry[1] in line]
            pictures_used.update(known)
            around='\n'.join(lines[max(0,number-10):number+11])
            if not known and '.allowsHitTesting(false)' not in around:touch_issues.append(f'{path.name}:{number+1}: a filled picture takes touches outside its frame')
    if path.name!='SteadySlider.swift':
        for number,action in slider_ends('\n'.join(lines)):
            if action and not harmless.fullmatch(action):touch_issues.append(f'{path.name}:{number}: a Slider that acts when the finger lets go is a SteadySlider')
assert not touch_issues,'Touch rules: '+'; '.join(sorted(set(touch_issues)))
assert pictures_used==square_pictures,'square_pictures in scripts/audit_presentation.py names a picture that is gone: '+repr(sorted(square_pictures-pictures_used))
# 84 · Engine rule. The playhead, the levels and the pad hits change thirty times a second, and a view whose drawing code reads one of them is drawn
# again each time with everything in it. An open menu was then built again and again until the app stopped answering (the Grid's tools menu). So a view
# that holds a menu, a picker or a text field leaves them to a small view of its own: `LiveReading`, `onEngineChange`, a leaf (Features/LiveReadings.swift).
# The performance's clock, the tape's input level, the MIDI counters and a capture's level are written as often. A view that builds such a holder with a
# closure builds it anew with every drawing too: SwiftUI cannot tell that a closure is the same.
engine_value=re.compile(r'\baudio\.(?:tick|clock|meters|peakHolds|padHits|countRemaining)\b|\btake\.(?:elapsed|waitingSeconds|level)\b|\bruntimeTrace(?:Report|CurrentState)\b'
                        r'|\b(?:live|performance)\.(?:seconds|beatsToLaunch)\b|\bmodel\.inputLevel\b|\bmidi\.(?:outputSent|lastMessage|fixtureReceivedNotes)\b|\bcapture\.(?:elapsed|waitingSeconds|trace)\b')
held_control=re.compile(r'\b(?:Menu|Picker|TextField|TextEditor|ControlGroup)\s*[({]|\.contextMenu\b')
def code_only(source):
    """The source with its comments and strings blanked, the code inside interpolations kept; every place stays where it was."""
    out=list(source);index=0
    def blank(start,end):
        for place in range(start,end):
            if out[place]!='\n':out[place]=' '
    while index<len(source):
        if source.startswith('//',index):
            end=source.find('\n',index);end=len(source) if end<0 else end;blank(index,end);index=end
        elif source.startswith('/*',index):
            end=source.find('*/',index);end=len(source) if end<0 else end+2;blank(index,end);index=end
        elif source[index]=='"':
            quote='"""' if source.startswith('"""',index) else '"';place=index+len(quote);begun=index
            while place<len(source) and not source.startswith(quote,place):
                if source.startswith('\\(',place):
                    end=balanced(source,place+1);blank(begun,place+2);inner=code_only(source[place+2:end-1]);out[place+2:end-1]=inner;begun=place=end-1
                else:place+=2 if source[place]=='\\' else 1
            place=min(len(source),place+len(quote));blank(begun,place);index=place
        else:index+=1
    return ''.join(out)
def drawing_only(code):
    """The code without what runs later (actions, tasks, changes) and without the closures that views of their own evaluate."""
    out=list(code)
    def blank(start,end):
        for place in range(start,end):
            if out[place]!='\n':out[place]=' '
    # A graph takes the playhead as a closure and reads it in a small view of its own (VocalPlayhead).
    for argument in re.finditer(r'\bplayhead\s*:\s*(?=\{)',code):blank(argument.end(),balanced(code,argument.end()))
    later=r'\.(?:onTapGesture|onLongPressGesture|accessibilityAction|accessibilityAdjustableAction|onChange|onAppear|onDisappear|task|onReceive|onEnded|onChanged|refreshable|onSubmit|onKeyPress)'
    for call in re.finditer(r'\bLiveReading(?=\()|\.onEngineChange(?=\()|\b(?:Task|IconButton|Button)(?=\s*[({])|'+later+r'\b',code):
        end=call.end();name=call[0].lstrip('.')
        arguments=re.match(r'\s*(?=\()',code[end:]);inside=''
        if arguments:
            closing=balanced(code,end+arguments.end());inside=code[end:closing]
            if name in ('LiveReading','onEngineChange') or re.search(r'\baction\s*:',inside):blank(end,closing)
            end=closing
        closure=re.match(r'\s*(?:perform\s*:\s*)?(?=\{)',code[end:])
        if closure and not (name=='Button' and re.search(r'\baction\s*:',inside)):blank(end,balanced(code,end+closure.end()))
    return ''.join(out)
def engine_readers(sources):
    """The views that hold a menu, a picker or a text field and draw from the running engine: (file, line, view, member)."""
    member=re.compile(r'\b(?:(var)\s+(\w+)([^={}\n]*)|(func)\s+(\w+)([^{}]*))\{');types={}
    for name,source in sources.items():
        code=drawing_only(code_only(source))
        spans=[(m.start(),balanced(code,m.end()-1),m[1],m[0]) for m in re.finditer(r'\b(?:struct|extension|class|enum)\s+(\w+)[^{]*\{',code)]
        for start,end,owner,_ in spans:
            held=types.setdefault(owner,{'members':{},'draws':set(),'functions':set(),'stored':{},'controls':False})
            nested=[(a,b) for a,b,_,_ in spans if a>start and b<end]
            own=''.join(' ' if any(a<=place<b for a,b in nested) else letter for place,letter in enumerate(code[start:end],start)) if nested else code[start:end]
            held['controls']|=bool(held_control.search(own))
            for stored in re.finditer(r'\b(?:let|var)\s+(\w+)\s*(?::\s*([A-Z]\w+)|=\s*([A-Z]\w+)\s*\()',own):held['stored'][stored[1]]=stored[2] or stored[3]
            for found in member.finditer(own):
                text=own[found.end()-1:balanced(own,found.end()-1)]
                # A function that gives nothing back is an action, whoever calls it.
                if found[4] and '->' not in found[6]:continue
                held['members'].setdefault(found[2] or found[5],[]).append((name,code.count('\n',0,start+found.start())+1,text))
                # What gives a view or a toolbar back is drawn; a plain value counts where one of those reads it.
                if re.search(r'\bsome\s+\w*(?:View|Content|Commands)\b',found[3] or found[6] or ''):held['draws'].add(found[2] or found[5])
                if found[4]:held['functions'].add(found[5])
    def children(held):
        """The views of the app that its drawing code builds with a closure of their own, trailing or between the brackets."""
        for key in held['draws']:
            for _,_,text in held['members'].get(key,[]):
                for call in re.finditer(r'(?<![\w.])([A-Z]\w+)\s*(?=[({])',text):
                    if 'body' not in types.get(call[1],{'members':{}})['members']:continue
                    end=balanced(text,call.end());inside=text[call.end():end]
                    if '{' in inside or re.match(r'\s*\{',text[end:]):yield call[1]
    grown=True
    while grown:
        grown=False
        for held in types.values():
            if not held['controls'] and any(types[child]['controls'] for child in children(held)):held['controls']=grown=True
    fast={(owner,key) for owner,held in types.items() for key,places in held['members'].items() if any(engine_value.search(text) for _,_,text in places)}
    grown=True
    while grown:
        grown=False
        for owner,held in types.items():
            for key,places in held['members'].items():
                if (owner,key) in fast:continue
                for _,_,text in places:
                    for call in re.finditer(r'(?<![\w.])(?:(\w+)\.)?(\w+)\b(\()?(?!\s*:)',text):
                        of=owner if call[1] in (None,'self') else {'session':'Session','audio':'AudioController'}.get(call[1]) or held['stored'].get(call[1])
                        if (of,call[2]) not in fast:continue
                        # Another object's function is called to do something; its properties and this view's own functions are read.
                        if call[2] in types[of]['functions'] and (of!=owner or not call[3]):continue
                        fast.add((owner,key));grown=True;break
                    if (owner,key) in fast:break
    return sorted((name,line,owner,key) for owner,key in fast if types[owner]['controls'] and 'body' in types[owner]['members'] and key in types[owner]['draws'] for name,line,text in types[owner]['members'][key])
engine_issues=engine_readers({path.name:path.read_text() for path in ui_paths+runtime_paths})
assert not engine_issues,'Engine rule: '+'; '.join(f'{name}:{line}: {owner}.{key} draws a view with a menu from the running engine' for name,line,owner,key in engine_issues)

# 84 · A search in the interface tests stops when it has found: `for … in 0..<12 where !row.isHittable { swipe }` asks all twelve times, also when the
# row was there from the start, and every question costs a second or two on the server (one test of the parts' table spent a minute on them).
search_issues=[f'{path.name}:{number}' for path in sorted((root/'UITests').glob('*.swift')) for number,line in enumerate(path.read_text().split('\n'),1)
               if re.search(r'\bfor _ in [^{]*\bwhere\b',line.split('//')[0])]
assert not search_issues,'A search loop ends with `if found { break }`: '+', '.join(search_issues)

# 84 · Every wait of the interface tests follows the machine: the server's Intel machines need two to four times as long. The waits of an element and of
# XCTWaiter do so by themselves (UITests/Host.swift); the waits of a test case are XCTest's own and carry the factor where they are called, and so do deadlines.
wait_issues=[f'{path.name}:{number}' for path in sorted((root/'UITests').glob('*.swift')) if path.name!='Host.swift' for number,line in enumerate(path.read_text().split('\n'),1)
             if re.search(r'(?<![\w.])(?:self\.)?(?:wait\(for:|waitForExpectations\(|fulfillment\(of:)|XCTWaiter\(\)|[dD]eadline\s*=\s*Date\(\)',line.split('//')[0]) and 'Host.pace' not in line]
assert not wait_issues,'A wait in the interface tests is given `* Host.pace`: '+', '.join(wait_issues)

def luminance(hex_value):
    values=[int(hex_value[i:i+2],16)/255 for i in (0,2,4)]
    linear=[v/12.92 if v<=0.04045 else ((v+0.055)/1.055)**2.4 for v in values]
    return sum(x*y for x,y in zip(linear,(.2126,.7152,.0722)))
def contrast(a,b):
    x,y=sorted((luminance(a),luminance(b)));return (y+.05)/(x+.05)
theme=(root/'App/Theme.swift').read_text()
tokens={name:(dark,light) for name,dark,light in re.findall(r'static\s+let\s+(\w+)\s*=\s*adaptive\(\s*0x([A-Fa-f0-9]{6})\s*,\s*0x([A-Fa-f0-9]{6})',theme)}
for index in (0,1):
    for background in ('ink','panel','raised'):
        assert contrast(tokens['muted'][index],tokens[background][index])>=4.5
    # 66: the loop's own accent (not harmony's amber) meets the same bar.
    for accent in ('mint','harmony','drums','bass','record','loop'):
        assert contrast(tokens[accent][index],tokens['ink'][index])>=4.5,f'{accent} contrast'
    assert tokens['loop']!=tokens['harmony'] and tokens['loop']!=tokens['mint'],'the loop has its own colour'
icon=root/'Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png'
data=icon.read_bytes();assert data[:8]==b'\x89PNG\r\n\x1a\n'
width,height,depth,color=struct.unpack('>IIBB',data[16:26])
assert (width,height,depth,color)==(1024,1024,8,2),'App Store icon must be opaque RGB 1024×1024'
print(f'Presentation audit passed: {len(catalogs["ru"])} EN/RU keys, placeholder parity, 11pt font floor, Liquid Glass rules ({len(still_pending)} pending), AA contrast tokens and opaque 1024px icon.')
