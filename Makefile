.PHONY: up down logs ps bootstrap

up:
	docker compose up -d --wait
	./scripts/bootstrap-localstack.sh

down:
	docker compose down

logs:
	docker compose logs -f

ps:
	docker compose ps

bootstrap:
	./scripts/bootstrap-localstack.sh
