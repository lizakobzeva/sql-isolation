# Отчёт: аномалии изоляции в SQL

**СУБД:** MySQL 8.0 (Docker, порт `3307`)  
**База:** `isolation_lab`  
**Скрипты:** `scripts/00_setup.sql` … `scripts/04_lost_update.sql`  
**Автозапуск:** `./run_demo.sh` (логи в `logs/`)

---

## Выбранные аномалии

Воспроизведены все четыре аномалии из задания:

| Аномалия | Таблица | Уровень изоляции / условие |
|----------|---------|----------------------------|
| Dirty read (грязное чтение) | `accounts` | `READ UNCOMMITTED` |
| Non-repeatable read (неповторяемое чтение) | `accounts` | `READ COMMITTED` |
| Phantom read (фантомное чтение) | `employees` | `READ COMMITTED` |
| Lost update (потерянное обновление) | `accounts` | без блокировок, read-modify-write |

---

## Подготовка окружения

```bash
cd /Users/lizakobzeva/Desktop/Study/sql-isolation
docker compose up -d
# дождаться готовности MySQL
docker exec sql-isolation-mysql mysqladmin ping -uroot -proot
./run_demo.sh
```

Ручной запуск в двух терминалах:

```bash
docker exec -it sql-isolation-mysql mysql -uroot -proot isolation_lab
```

Перед каждой демонстрацией: `source` или выполнить `scripts/00_setup.sql`.

---

## 1. Dirty read (грязное чтение)

### Суть

Транзакция B читает данные, которые транзакция A изменила, но ещё **не закоммитила**. Если A откатывается, B опиралась на несуществующее состояние.

### Транзакции

| Шаг | Сессия A | Сессия B |
|-----|----------|----------|
| 1 | `READ UNCOMMITTED`, `START TRANSACTION` | |
| 2 | `UPDATE accounts SET balance = 500 WHERE id = 1` | |
| 3 | | `READ UNCOMMITTED`, `START TRANSACTION` |
| 4 | | `SELECT balance ...` → **500** |
| 5 | `ROLLBACK` | |
| 6 | баланс снова **1000** | |

### Результат (лог `logs/01_dirty_read.log`)

```
step          balance
B: dirty read 500.00      ← прочитано незакоммиченное значение

step                    balance
A: after rollback       1000.00   ← откат показал, что чтение B было «грязным»
```

### Как избежать

- Не использовать `READ UNCOMMITTED` (в MySQL по умолчанию `REPEATABLE READ`).
- Читать только закоммиченные данные (`READ COMMITTED` и выше).
- В PostgreSQL уровень `READ UNCOMMITTED` фактически ведёт себя как `READ COMMITTED`, поэтому dirty read там не воспроизводится.

---

## 2. Non-repeatable read (неповторяемое чтение)

### Суть

В одной транзакции A дважды читает одну строку, а между чтениями транзакция B меняет и коммитит её — второе чтение даёт **другое** значение.

### Транзакции

| Шаг | Сессия A (`READ COMMITTED`) | Сессия B |
|-----|-----------------------------|----------|
| 1 | `SELECT balance` → **1000** | |
| 2 | | `UPDATE balance = 750`, `COMMIT` |
| 3 | `SELECT balance` → **750** | |

### Результат (лог `logs/02_non_repeatable_read.log`)

```
A: first read   1000.00
A: second read   750.00   ← значение изменилось внутри одной транзакции A
```

### Как избежать

- Уровень `REPEATABLE READ` или `SERIALIZABLE` — повторное чтение той же строки в транзакции A стабильно (в MySQL InnoDB за счёт snapshot).
- Явная блокировка строки: `SELECT ... FOR UPDATE` до завершения бизнес-логики.

---

## 3. Phantom read (фантомное чтение)

### Суть

Транзакция A дважды выполняет **один и тот же запрос с условием** (диапазон), а B вставляет новую строку, попадающую в условие. Второй запрос A видит «лишние» строки — **фантомы**.

### Транзакции

| Шаг | Сессия A (`READ COMMITTED`) | Сессия B |
|-----|-----------------------------|----------|
| 1 | `COUNT(*) WHERE age > 25` → **2** | |
| 2 | | `INSERT (Petr, 40)`, `COMMIT` |
| 3 | `COUNT(*) WHERE age > 25` → **3** | |

### Результат (лог `logs/03_phantom_read.log`)

```
A: first count   2
A: second count  3    ← появилась «фантомная» строка Petr
```

### Как избежать

- `REPEATABLE READ` (в InnoDB снимок покрывает и диапазоны для обычных SELECT).
- `SERIALIZABLE`.
- Блокировки диапазона: `SELECT ... FOR UPDATE` / `LOCK IN SHARE MODE` на нужном диапазоне ключей.
- Идемпотентные ограничения (UNIQUE) там, где вставка дубликата недопустима.

---

## 4. Lost update (потерянное обновление)

### Суть

Две транзакции читают одно значение, каждая прибавляет своё смещение и пишет результат. Вторая перезаписывает первую — одно из изменений **теряется**.

### Транзакции

| Шаг | Сессия A | Сессия B |
|-----|----------|----------|
| 1 | читает balance = **1000** | |
| 2 | | читает balance = **1000** |
| 3 | | пишет 1000+200=**1200**, `COMMIT` |
| 4 | пишет 1000+100=**1100**, `COMMIT` | |

Ожидали бы **1300** (1000+100+200), фактически **1200** — инкремент A (+100) потерян.

### Результат (лог `logs/04_lost_update.log`)

```
A: read           1000.00
B: read           1000.00
final             1200.00    ← только +200 от B сохранилось
A: wrote +100     1100.00    ← уже после того, как B закоммитил 1200
```

### Как избежать

- **Пессимистично:** `SELECT balance FROM accounts WHERE id = 1 FOR UPDATE` перед расчётом.
- **Оптимистично:** версионирование (`UPDATE ... SET balance = ..., version = version + 1 WHERE id = 1 AND version = @old_version`).
- Атомарный инкремент: `UPDATE accounts SET balance = balance + 100 WHERE id = 1` без предварительного чтения в приложении.
- Сериализация критической секции на уровне приложения или `SERIALIZABLE`.

---

## Скриншоты

Для сдачи можно приложить:

1. Скриншоты терминала с выводом `./run_demo.sh`.
2. Скриншоты файлов из папки `logs/` (готовые логи прогона).
3. Скриншоты двух окон `mysql` при ручном воспроизведении по комментариям в `scripts/01_*.sql` … `scripts/04_*.sql`.

Текстовые логи прогона уже сохранены в репозитории:

- `logs/01_dirty_read.log`
- `logs/02_non_repeatable_read.log`
- `logs/03_phantom_read.log`
- `logs/04_lost_update.log`

---

## Структура сдачи

```
sql-isolation/
├── docker-compose.yml
├── run_demo.sh
├── scripts/
│   ├── 00_setup.sql
│   ├── 01_dirty_read.sql
│   ├── 02_non_repeatable_read.sql
│   ├── 03_phantom_read.sql
│   └── 04_lost_update.sql
├── logs/              # результаты прогона
└── REPORT.md          # этот отчёт
```
