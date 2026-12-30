#!/usr/bin/env python3
from pathlib import Path
import json, os, subprocess, sys, tempfile
binary=sys.argv[1]
def verify(args, text=None, code=0):
    p=subprocess.run([binary,*args],input=text,text=True,capture_output=True,timeout=30)
    assert p.returncode==code,(args,p.returncode,p.stderr)
    return p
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
    if sys.platform!="darwin": verify(["--app",str(path)],code=2)
print("CLI smoke passed")
