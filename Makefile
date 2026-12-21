.PHONY: build up check report guard-build

build: guard-build
	docker compose build --pull=false web

up:
	bash ./deploy.sh

check:
	bash ./check.sh

report:
	bash ./analyze.sh

guard-build:
	@test -f .env || { echo "ERROR: 请先运行 init.sh"; exit 1; }
	@set -e; \
	ids=$$(docker compose ps -aq web); \
	for cid in $$ids; do \
	    owner=$$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$$cid"); \
	    if [ "$$owner" != "$$(pwd -P)" ]; then \
	        echo "ERROR: 已有 web 容器属于其他工作区"; \
	        exit 1; \
	    fi; \
	done
