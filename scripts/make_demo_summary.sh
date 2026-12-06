#!/usr/bin/env bash
# 生成演示用统计结果 out/demo/summary.csv（三列 metric,dimension,value）
# 与真实结果 out/real/summary.csv 隔离，互不覆盖
set -euo pipefail
cd "$(dirname "$0")/.." || exit 1
mkdir -p out/demo

python3 - <<'PY'
import random, os
random.seed(20261206)

TOTAL = 100000
OUT = "out/demo/summary.csv"

# 24 小时权重（工作时段高、凌晨低）
w = [6,4,3,3,4,7,14,26,42,52,58,55,46,50,56,60,58,50,42,36,28,20,13,8]
s = sum(w)
hourly = [int(TOTAL * x / s) for x in w]
hourly[-1] += TOTAL - sum(hourly)

# 5 个状态码，合计等于总数
code_ratio = [(200, 0.902), (304, 0.052), (404, 0.031), (500, 0.011), (502, 0.004)]
status = [[c, int(TOTAL * r)] for c, r in code_ratio]
status[-1][1] += TOTAL - sum(v for _, v in status)

top = [
    ("/api/logs", 28410), ("/api/stats", 19655), ("/", 14208),
    ("/static/app.js", 9877), ("/static/style.css", 8210),
    ("/health", 0), ("/api/alert", 5104), ("/favicon.ico", 4211),
]
top = [(u, n) for u, n in top if n > 0]

rows = ["metric,dimension,value"]
rows.append("total_requests,all,%d" % TOTAL)
rows.append("unique_ips,all,%d" % 3721)
for u, n in top:
    rows.append("top_url,%s,%d" % (u, n))
for c, n in status:
    rows.append("status_code,%d,%d" % (c, n))
rows.append("error_5xx,500,%d" % dict(status)[500])
rows.append("error_5xx,502,%d" % dict(status)[502])
for h in range(24):
    rows.append("hourly,%02d,%d" % (h, hourly[h]))

os.makedirs("out/demo", exist_ok=True)
with open(OUT, "w", encoding="utf-8", newline="") as f:
    f.write("\n".join(rows) + "\n")

print("已生成 %s" % OUT)
print("校验：total=%d  sum(hourly)=%d  sum(status)=%d" % (TOTAL, sum(hourly), sum(v for _, v in status)))
PY
