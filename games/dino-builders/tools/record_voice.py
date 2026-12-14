import sys, json, subprocess, soundfile as sf, numpy as np
from kokoro_onnx import Kokoro
kd, out = sys.argv[1], sys.argv[2]
h=json.load(open(sys.argv[3]))
W="zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".split()
lines={}  # key text -> spoken text
for x in h:
    f,t=x.split('|',1)
    if f!='answer': lines[t]=t
for p in ['Yes!','Great job!','You got it!','Roar-some!','Super builder!','Wow!',"Hmm, let's count together!",
          'Hooray! You built a whole building! A new dino joins your crew!',"Hi! I am a dino builder. Let's count! One, two, three!"]:
    lines[p]=p
lines["Roar-some!"]="Roarsome!"
for n in range(1,21):
    lines[str(n)]=W[n].capitalize()+"!"
    lines[f"{n}! Find the picture with {n}."]=f"{W[n].capitalize()}! Find the picture with {W[n]}."
k=Kokoro(f"{kd}/kokoro-v1.0.int8.onnx", f"{kd}/voices-v1.0.bin")
man={}
for i,(key,txt) in enumerate(sorted(lines.items())):
    s,sr=k.create(txt,voice="am_puck",speed=0.95,lang="en-us")
    # trim leading/trailing near-silence so counting feels snappy
    idx=np.where(np.abs(s)>0.01)[0]
    if len(idx): s=s[max(0,idx[0]-int(.03*sr)):idx[-1]+int(.08*sr)]
    sf.write("/tmp/claude-0/s/144139701945/scratchpad/t.wav",s,sr)
    fid=f"l{i:03d}"
    subprocess.run(["ffmpeg","-y","-loglevel","error","-i","/tmp/claude-0/s/144139701945/scratchpad/t.wav","-ac","1","-b:a","40k",f"{out}/{fid}.mp3"],check=True)
    man[key]=fid
json.dump(man,open(f"{out}/manifest.json","w"),indent=0)
print(len(man),"clips")
