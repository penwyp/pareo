#!/usr/bin/env python3
from pathlib import Path
import json, os, subprocess, sys, tempfile, pty, select, fcntl, struct, termios, time, signal, errno
binary=sys.argv[1]
def verify(args, text=None, code=0):
    p=subprocess.run([binary,*args],input=text,text=True,capture_output=True,timeout=30)
    assert p.returncode==code,(args,p.returncode,p.stderr)
    return p
def tty_run(args, *, graphics=False, quit_on=None):
    pid,fd=pty.fork()
    if pid==0:
        env=os.environ.copy()
        env.pop("NO_COLOR",None)
        env["TERM"]="xterm-ghostty" if graphics else "xterm-256color"
        env["TERM_PROGRAM"]="ghostty" if graphics else "test"
        os.execve(binary,[binary,*args],env)
    out=bytearray();status=None;sent=False
    try:
        fcntl.ioctl(fd,termios.TIOCSWINSZ,struct.pack("HHHH",24,90,0,0))
        limit=time.monotonic()+20
        while time.monotonic()<limit:
            if select.select([fd],[],[],.1)[0]:
                try:
                    chunk=os.read(fd,65536)
                    if not chunk:break
                    out.extend(chunk)
                except OSError as e:
                    if e.errno==errno.EIO:break
                    raise
            if quit_on and quit_on in out and not sent:
                os.write(fd,b"q");sent=True
            got,result=os.waitpid(pid,os.WNOHANG)
            if got:status=result;break
        if status is None:
            for _ in range(20):
                got,result=os.waitpid(pid,os.WNOHANG)
                if got:status=result;break
                time.sleep(.05)
            if status is None:
                os.kill(pid,signal.SIGTERM);_,status=os.waitpid(pid,0)
        assert os.WIFEXITED(status) and os.WEXITSTATUS(status)==0,(args,status,bytes(out[-1000:]))
        return bytes(out)
    finally:os.close(fd)
with tempfile.TemporaryDirectory() as directory:
    path=Path(directory)/"中文 空格.md"
    path.write_text("# 读者\n\n**Bold**\n\n```mermaid\nflowchart TD\nA[Start] --> B[End]\n```")
    p=verify(["--print","--metrics","--width","80","--theme","light",str(path)])
    assert all(x in p.stdout for x in ["读者","Bold","Start","End"])
    assert "\x1b" not in p.stdout
    record=json.loads(p.stderr)
    assert record["diagrams"]==1 and record["bytes"]==path.stat().st_size
    assert "中文" in verify(["--plain","-"],"literal \n中文\n").stdout
    assert verify(["--version"]).stdout.startswith("Pareo")
    assert verify(["--help"]).stdout.startswith("pareo")
    verify(["--width","0",str(path)],code=2)
    verify([str(path)+".missing"],code=2)
    verify(["--app","-"],code=2)
    if sys.platform!="darwin": verify(["--app",str(path)],code=2)
    assert "native graphics unavailable" in verify(["--graphics","--print",str(path)]).stderr
    assert b"pareo" in tty_run([])
    assert b"Bold" in tty_run(["--print",str(path)])
    if os.access("/usr/bin/less",os.X_OK):
        longfile=Path(directory)/"long.txt"
        longfile.write_text("Read first marker\n"+"Another line\n"*120)
        assert b"Read first marker" in tty_run([str(longfile)],quit_on=b"Read first marker")
    if sys.platform=="darwin":
        vector=tty_run(["--graphics","--print",str(path)],graphics=True)
        assert b"\x1b_Gf=100" in vector and b"iVBORw0" in vector
        invalid=Path(directory)/"invalid.md"
        invalid.write_text("```mermaid\nunsupported source\n```")
        degraded=tty_run(["--graphics","--print",str(invalid)],graphics=True)
        assert b"unsupported source" in degraded and b"\x1b_Gf=100" not in degraded
print("CLI smoke passed")
