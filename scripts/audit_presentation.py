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
