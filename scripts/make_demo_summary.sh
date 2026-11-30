#!/bin/sh
# 生成一份符合接口约定（metric,dimension,value）的演示用 summary.csv
# 用途：C 尚未产出真实结果时，用于看板联调与截图；不是正式统计结果
# 用法：bash scripts/make_demo_summary.sh [输出路径]   默认 out/summary.csv
set -eu

OUT="${1:-out/summary.csv}"
mkdir -p "$(dirname "$OUT")"

awk 'BEGIN {
  total = 100000;
  print "metric,dimension,value";
  print "total_requests,all," total;
  print "unique_ips,all,4820";

  n = split("/,/index.html,/api/search,/api/detail,/login,/static/app.js,/static/style.css,/favicon.ico", u, ",");
  c[1]=32000; c[2]=21000; c[3]=18000; c[4]=11000; c[5]=8000; c[6]=5000; c[7]=3000; c[8]=2000;
  for (i = 1; i <= n; i++) printf "top_url,%s,%d\n", u[i], c[i];

  s[1]=200; v[1]=95000;
  s[2]=304; v[2]=2000;
  s[3]=404; v[3]=1000;
  s[4]=500; v[4]=1500;
  s[5]=502; v[5]=500;
  for (i = 1; i <= 5; i++) printf "status_code,%d,%d\n", s[i], v[i];

  print "error_5xx,500,1500";
  print "error_5xx,502,500";

  split("3200 2600 2000 1600 1500 2000 3600 5200 6800 7200 6000 5600 5200 4800 4600 5000 5800 6400 6600 6100 5400 4600 4000 3600", w, " ");
  sum = 0;
  for (i = 1; i <= 24; i++) sum += w[i];
  acc = 0;
  for (i = 1; i <= 24; i++) {
    val = int(w[i] / sum * total);
    if (i == 24) val = total - acc;
    acc += val;
    printf "hourly,%02d,%d\n", i - 1, val;
  }
}' > "$OUT"

echo "已生成演示数据：$OUT"
awk -F, 'NR>1 { s[$1","$2]+=$3; t[$1]+=$3 } END {
  st=0; ho=0; e5=0; f5=0;
  for (k in s) {
    split(k, p, ",");
    if (p[1] == "status_code") st += s[k];
    if (p[1] == "status_code" && p[2] >= 500 && p[2] < 600) f5 += s[k];
    if (p[1] == "hourly") ho += s[k];
    if (p[1] == "error_5xx") e5 += s[k];
  }
  printf "自校验：status=%d hourly=%d total=%d | 5xx明细=%d 状态码5xx=%d\n", st, ho, t["total_requests"], e5, f5;
}' "$OUT"
