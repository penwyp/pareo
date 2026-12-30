#!/usr/bin/env python3
from pathlib import Path
import json, os, subprocess, sys, tempfile, pty, select, fcntl, struct, termios, time, signal, errno, re
binary=sys.argv[1] if len(sys.argv)>1 else str(Path(__file__).resolve().parents[1]/".build/debug/pareo")
def verify(args, text=None, code=0, *, env=None):
    p=subprocess.run([binary,*args],input=text,text=True,capture_output=True,timeout=30,env=env)
    assert p.returncode==code,(args,p.returncode,p.stderr)
    return p
def tty_run(args, *, graphics=False, quit_on=None, no_color=None):
    pid,fd=pty.fork()
    if pid==0:
        env=os.environ.copy()
        env.pop("NO_COLOR",None)
        env.pop("LESS",None)
        if no_color is not None: env["NO_COLOR"]=no_color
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
    style=Path(directory)/"style.md"
    style.write_text("**Bold** *Italic* `code` ~~deleted~~\n\n> Quote\n\n---\n\n```swift\nlet x = 1\n```")
    colored=tty_run(["--print",str(style)])
    for label in ["Bold","Italic","code","deleted","│","─","swift"]:
        assert re.search(rb"\x1b\[[0-9;]+m"+label.encode(), colored), (label,colored)
    plain=verify(["--print","--width","90",str(style)]).stdout
    assert "\x1b" not in plain and "let x = 1" in plain
    assert tty_run(["--print","--width","90","--no-color",str(style)]).replace(b"\r\n",b"\n")==plain.encode()
    assert b"\x1b" not in tty_run(["--print","--no-color",str(style)])
    assert b"\x1b" not in tty_run(["--print",str(style)],no_color="1")
    assert b"\x1b[" in tty_run(["--print",str(style)],no_color="")
    sentence="Storage service Backend RID path/to/cluster"
    wrapped=verify(["--width","20","-"], sentence).stdout.rstrip("\n")
    assert wrapped.replace("\n","")==sentence and all(len(row)<=20 for row in wrapped.splitlines())
    assert all(word in wrapped for word in sentence.split())
    env=dict(os.environ,COLUMNS=" \t24 ")
    assert verify(["-"],"a"*40,env=env).stdout.splitlines()==["a"*24,"a"*16]
    assert verify(["--width","32","-"],"a"*40,env=env).stdout.splitlines()==["a"*32,"a"*8]
    diagrams=Path(directory)/"diagrams.md"
    diagrams.write_text("""```mermaid
flowchart TD
    A["数据源<br/>地域"] --> B["客户"]
```

```mermaid
erDiagram
    CUSTOMER ||--o{ INSTANCE : owns
    CUSTOMER {
        bigint id PK "客户标识"
    }
    INSTANCE {
        bigint customer_id FK "关联客户"
    }
```
""")
    art=verify(["--print","--width","90",str(diagrams)]).stdout
    assert all(x in art for x in ["数据源","地域","客户标识","关联客户","PK","FK","owns","┌","┘"]),art
    assert not any(x in art for x in ["<br","flowchart TD","erDiagram","\x1b"]),art
    rich=tty_run(["--print","--width","90",str(diagrams)]).replace(b"\r\n",b"\n")
    assert re.sub(rb"\x1b\[[0-9;]+m",b"",rich)==art.encode()
    table="| Service | Message |\n|---|---|\n| Backend | " + "one two three "*5 + "|"
    narrow=verify(["--width","32","-"],table).stdout.splitlines()
    wide=verify(["--width","100","-"],table).stdout.splitlines()
    assert len(narrow)>len(wide) and max(map(len,narrow))<=32<max(map(len,wide))
    assert " ".join(narrow).count("three")==5 and "Backend" in "".join(narrow)
    if os.access("/usr/bin/less",os.X_OK):
        longfile=Path(directory)/"long.txt"
        longfile.write_text("Read first marker\n"+"Another line\n"*120+"Final marker\n")
        assert b"Read first marker" in tty_run([str(longfile)],quit_on=b"Read first marker")
        for flags,env in [(["--no-color"],None),([],"1")]:
            page=tty_run([*flags,str(longfile)],quit_on=b"Read first marker",no_color=env)
            assert b"Read first marker" in page and b"Final marker" not in page
        assert b"Final marker" in tty_run(["--print","--no-color",str(longfile)])
        longfile.write_text("中"*50+"\n"+"More\n"*60)
        page=tty_run([str(longfile)],quit_on="q 退出".encode())
        assert "90 列" in page.decode() and "← → 横移" in page.decode()
    if sys.platform=="darwin":
        path.write_text(path.read_text().replace("B[End]", "B[End]\nstyle A fill:#fff"))
        vector=tty_run(["--graphics","--print",str(path)],graphics=True)
        assert b"\x1b_Gf=100" in vector and b"iVBORw0" in vector
        assert "已忽略".encode() not in vector
        wide_graph=Path(directory)/"wide.mmd"
        wide_graph.write_text("flowchart LR\nA[An intentionally wide diagram label for a narrow terminal] --> B")
        limited=tty_run(["--graphics","--print","--width","20",str(wide_graph)],graphics=True)
        assert limited.split(b";",1)[0].endswith(b",c=20")
        invalid=Path(directory)/"invalid.md"
        invalid.write_text("```mermaid\nunsupported source\n```")
        degraded=tty_run(["--graphics","--print",str(invalid)],graphics=True)
        assert b"unsupported source" in degraded and b"\x1b_Gf=100" not in degraded
print("CLI smoke passed")
