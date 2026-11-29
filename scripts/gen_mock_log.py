#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 10 万行模拟访问日志：data/logs/access.log
用法：python3 scripts/gen_mock_log.py [行数]
格式接近 Nginx combined，便于后续统计脚本按同一规则解析。
"""
import random
import sys
from datetime import datetime, timedelta

PATHS = ["/", "/index.html", "/api/search", "/api/detail", "/health",
         "/static/app.js", "/static/style.css", "/favicon.ico"]
CODES = [200] * 82 + [201] * 3 + [301] * 2 + [304] * 5 + [404] * 5 + [500] * 3
UAS = ["Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
       "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
       "Mozilla/5.0 (X11; Linux x86_64) curl/8.5"]


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
    random.seed(2026)
    start = datetime(2026, 11, 20, 0, 0, 0)
    step = timedelta(seconds=86400 * 7 / n)

    with open("data/logs/access.log", "w", encoding="utf-8") as f:
        for i in range(n):
            ts = start + step * i
            ip = "10.%d.%d.%d" % (random.randint(0, 3), random.randint(0, 255), random.randint(1, 254))
            path = random.choice(PATHS)
            code = random.choice(CODES)
            size = random.randint(200, 8000)
            ua = random.choice(UAS)
            f.write('%s - - [%s] "GET %s HTTP/1.1" %d %d "-" "%s"\n'
                    % (ip, ts.strftime("%d/%b/%Y:%H:%M:%S +0800"), path, code, size, ua))

    print("已生成 data/logs/access.log：%d 行" % n)


if __name__ == "__main__":
    main()
