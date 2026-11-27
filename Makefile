.PHONY: test test-backend test-mobile test-mobile-e2e compose-prod health

test: test-backend test-mobile

test-backend:
	cd backend && (test -x .venv/bin/pytest && .venv/bin/pytest -q || python3 -m pytest -q)

test-mobile:
	cd mobile && flutter analyze && flutter test

# Тот же сценарий карты, что в GitHub Actions на эмуляторе. Нужен запущенный Android-эмулятор.
test-mobile-e2e:
	cd mobile && flutter test integration_test/map_flow_test.dart

compose-prod:
	docker compose -f docker-compose.prod.yml up -d --build

health:
	curl -fsS http://127.0.0.1:8096/health
	curl -fsS http://127.0.0.1:8096/api/v1/feed/status
