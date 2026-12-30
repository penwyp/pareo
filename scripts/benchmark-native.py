#!/usr/bin/env python3
"""Synthetic CLI-only process timings. No user corpus or network."""
from pathlib import Path
import json, statistics, subprocess, sys, tempfile, time, math

def pct(values, fraction):
    return sorted(values)[max(0,math.ceil(len(values)*fraction)-1)]
def benchmark(bin_path, repeat=7):
    with tempfile.TemporaryDirectory() as directory:
        root=Path(directory)
        mixed="# 中文技术文档\n\n"+"数据写入延迟与资源管理 mixed emoji 🧠"*260+"\n\n"
        examples={
            "short.md":"# Technical reader\n\n**Status** and 中文.\n\n| Name | Value |\n|---|---|\n| A | 10 |",
            "24-diagrams.md":"\n\n".join(f"## Figure {i}\n\n```mermaid\nflowchart TD\nA[Source {i}] --> B[Middle]\nC[Other] --> D[End]\nB --> D\n```" for i in range(24)),
            "434-edges.md":"```mermaid\nflowchart TD\n"+"\n".join(f"N{i} --> N{i+1}" for i in range(434))+"\n```",
            "large.md":("# Storage\n\n"+"0123456789"*1000+"\n\n")*1047,
            "large.txt":"x"*(10*1024*1024),
            "large-cn.md":mixed*(10*1024*1024//len(mixed.encode())),
        }
        results=[]
        for name,body in examples.items():
            path=root/name;path.write_text(body)
            rows=[]
            for _ in range(repeat):
                t=time.perf_counter()
                p=subprocess.run([bin_path,"--print","--no-color","--width","120","--metrics",str(path)],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,check=True,timeout=30)
                row=json.loads(p.stderr);row["processMs"]=(time.perf_counter()-t)*1000;rows.append(row)
            row=dict(name=name, bytes=rows[0]["bytes"],diagrams=rows[0]["diagrams"],samples=repeat)
            for metric in ["readParseMs","renderMs","processMs"]:
                vals=[x[metric] for x in rows]
                row[metric]={ "p50":round(statistics.median(vals),2), "p95":round(pct(vals,.95),2), "max":round(max(vals),2) }
            results.append(row)
        return results
if __name__=="__main__":
    print(json.dumps(benchmark(sys.argv[1],int(sys.argv[2]) if len(sys.argv)>2 else 7),indent=2))
