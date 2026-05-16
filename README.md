# SQL Isolation Practice

Практика по аномалиям изоляции транзакций.

## Быстрый старт

```bash
docker compose up -d
./run_demo.sh
```

Логи: `logs/`. Отчёт: [REPORT.md](REPORT.md).

## Ручное воспроизведение

```bash
docker exec -it sql-isolation-mysql mysql -uroot -proot isolation_lab
```

Откройте второй терминал с той же командой. Выполняйте шаги из комментариев в `scripts/01_dirty_read.sql` … `scripts/04_lost_update.sql`.

Перед каждым экспериментом сбросьте данные:

```bash
docker exec -i sql-isolation-mysql mysql -uroot -proot < scripts/00_setup.sql
```
