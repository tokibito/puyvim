import winpty,time,threading,os,sys
exe=os.path.abspath('debug/probe.exe')
def go(cmd):
    p=winpty.PtyProcess.spawn(cmd,dimensions=(24,100)); out=[]
    def r():
        try:
            while True: out.append(p.read(4096))
        except Exception: pass
    threading.Thread(target=r,daemon=True).start()
    time.sleep(2 if 'ps ' not in ' '.join(cmd) else 5); p.write('ab'); time.sleep(.5); p.write('c\r'); time.sleep(.5); p.write('q\r'); time.sleep(1)
    print('=====',cmd,'alive',p.isalive()); print(repr(''.join(out))[:900],flush=True); p.terminate(True)
C=os.environ['COMSPEC']
for a in ('raw','cooked','inherit raw','conin raw','conin cooked','cmd raw','con raw'): go([exe]+a.split())
for a in ('conin raw','conin cooked','cmd raw','con raw','ps raw'): go([C,'/d','/c','echo hi | '+exe+' '+a])
