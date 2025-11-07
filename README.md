# pg_performance_tasks

# Воспроизведение тестов

Используя данный репозиторий, вы можете локально воспроизвести все тесты из отчёта.

## Требования

- **Docker** и **Docker Compose** должны быть установлены.  
- Для запуска через **Makefile** требуется Unix-подобная система: **macOS** или **Linux**.

## Запуск

Каждый тест запускается отдельно.  
Для примера:

```bash
git clone https://github.com/boosterKRD/pg_performance_tasks.git
cd pg_performance_tasks

make task1 SCALE=1000000
make task2 SCALE=2000000
make task3 SCALE=2500000
```

Параметр `SCALE` определяет количество строк, генерируемых в тестовом датасете.  
Если вы измените это значение, результаты могут отличаться от тех, что приведены в отчёте (из-за изменения размера данных).

## Примечание

Все тесты выполняются в изолированном Docker-окружении.  
При запуске Makefile автоматически создаются контейнеры, прогружается тестовый dataset и выполняется SQL-скрипт `/task.sql`.  
После завершения работы контейнеры и временные данные удаляются.


## Additional commands if needed 
```bash
docker compose up -d
docker exec -it pg17-test psql -U postgres -c "show shared_buffers;"
docker exec -u postgres pg17-test psql -d testdb -f /task3.sql
psql -h localhost -U postgres -p 5444 -d testdb

docker logs -f pg17-test
```