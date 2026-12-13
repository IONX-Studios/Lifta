import json,re,sys
d=sys.argv[1]
info=json.load(open(d+'/info.json'))['results']
imgs=json.load(open(d+'/images.json'))['results']
vids=json.load(open(d+'/videos.json'))['results']
app=[l.strip() for l in open(d+'/app.txt') if l.strip()]
media={}
for i in imgs: media.setdefault(i['exercise'],{'img':[],'vid':[]})['img'].append(i)
for v in vids: media.setdefault(v['exercise'],{'img':[],'vid':[]})['vid'].append(v)
def norm(s):
    s=s.lower().replace('-',' ').replace('dumbbell','db').replace('barbell','bb')
    s=re.sub(r'[^a-z ]','',s); s=re.sub(r'\b(s|es)\b','',s)
    return ' '.join(w.rstrip('s') for w in s.split())
names={}
for e in info:
    if e['id'] not in media: continue
    for t in e['translations']:
        if t['language']==2: names[norm(t['name'])]=(e['id'],t['name'])
        for a in t.get('aliases',[]) if t['language']==2 else []: names[norm(a['alias'])]=(e['id'],t['name'])
out={};miss=[]
for n in app:
    k=norm(n)
    hit=names.get(k)
    if not hit:
        ws=set(k.split());best=(0,None)
        for nk,v in names.items():
            s=len(ws&set(nk.split()))/len(ws|set(nk.split()))
            if s>best[0]: best=(s,v)
        if best[0]>=0.6: hit=best[1]
    if hit: out[n]=hit
    else: miss.append(n)
for k,v in out.items(): print(f'{k:35} -> {v[1]}  img={len(media[v[0]]["img"])} vid={len(media[v[0]]["vid"])}')
print(len(out),'matched; missing:',miss)
over={'Barbell Bench Press':73,'Dumbbell Bench Press':75,'Reverse Curl':1290,'Pec Deck':135,'Cable Pushdown':805,'Skull Crusher':246,
'Barbell Row':83,'EZ Bar Curl':94,'Back Squat':615,'Low-to-High Cable Fly':1690,'Seated Dumbbell Press':567,'Upright Row':693,
'Rope Overhead Extension':1513,'T-Bar Row':513,'Shrug':572,'Dumbbell Row':81,'Bench Dip':197,'Hanging Leg Raise':979,'Decline Sit-up':427,
'Hand Gripper':279,'Cable Curl':95,'Lying Leg Curl':365,'Diamond Push-up':1086,'Leg Press Calf Raise':146}
drop={'Nordic Curl','Single-Leg Calf Raise'}
lic={l:(s,u) for l,s,u in [(1,'CC BY-SA 3.0','https://creativecommons.org/licenses/by-sa/3.0/'),(2,'CC BY-SA 4.0','https://creativecommons.org/licenses/by-sa/4.0/'),(3,'CC0','https://creativecommons.org/publicdomain/zero/1.0/'),(4,'CC BY 4.0','https://creativecommons.org/licenses/by/4.0/')]}
res={}
ids={k:v[0] for k,v in out.items() if k not in drop}; ids.update(over)
for n,i in sorted(ids.items()):
    m=media.get(i)
    if not m: print('NO MEDIA',n); continue
    def item(x,key):
        s,u=lic.get(x['license'],('CC BY-SA 4.0',''))
        a=x['license_author'] or 'wger.de contributors'
        return {'url':x[key],'credit':f'{a} · {s} · wger.de'}
    res[n]={'images':[item(x,'image') for x in sorted(m['img'],key=lambda x:not x['is_main']) if not x['is_ai_generated']][:3],
            'videos':[item(x,'video') for x in sorted(m['vid'],key=lambda x:x['size'])][:2]}
json.dump(res,open(d+'/../ExerciseMedia.json','w'),indent=0,sort_keys=True)
print(len(res),'exercises with media')
