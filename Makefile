.PHONY: test test-backend test-mobile compose-prod

test: test-backend test-mobile

test-backend:
	cd backend && (test -x .venv/bin/pytest && .venv/bin/pytest -q || python3 -m pytest -q)

test-mobile:
	cd mobile && flutter analyze && flutter test

compose-prod:
	docker compose -f docker-compose.prod.yml up -d --build
