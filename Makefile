COMPOSE := docker compose -f postgresql/docker-compose.yml

.PHONY: all docker-up docker-reset build run stop lint

all: run

docker-up:
	$(COMPOSE) up -d --build
	@until docker exec ponyircbot-postgres pg_isready -U postgres -d ponyircbot >/dev/null 2>&1; do sleep 1; done

docker-reset:
	$(COMPOSE) down -v
	$(MAKE) docker-up

build:
	corral run -- ponyc -D openssl_3.0.x .

run: docker-up build
	@chmod 0600 ~/.pgpass 2>/dev/null || true
	@pkill PonyIRCBot || true
	@nohup ./PonyIRCBot >/dev/null 2>&1 &
	@sleep 2
	@pgrep -a PonyIRCBot || true

stop:
	@pkill PonyIRCBot || true
	$(COMPOSE) stop

lint:
	corral run -- pony-lint
