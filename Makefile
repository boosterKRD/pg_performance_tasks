.PHONY: task1 task2 task3 clean

SCALE ?= 1000000
export TASK ?=

define RUN
	TASK=$(1) SCALE=$(SCALE) docker compose up -d
	@echo "⏳ Waiting for PostgreSQL to become ready and dataset to load..."
	until docker exec pg17-test bash -lc 'pg_isready -U postgres -d testdb -h 127.0.0.1'; do \
		echo "   still initializing, please wait..."; \
		sleep 5; \
	done
	docker exec -u postgres pg17-test psql -d testdb -f /task.sql
	docker compose down -v --rmi local --remove-orphans
endef

task1:
	$(call RUN,1)

task2:
	$(call RUN,2)

task3:
	$(call RUN,3)

clean:
	SCALE= docker compose down -v --rmi all --remove-orphans