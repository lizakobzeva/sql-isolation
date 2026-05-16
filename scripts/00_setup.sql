-- База и таблицы для демонстрации аномалий изоляции
USE isolation_lab;

DROP TABLE IF EXISTS accounts;
DROP TABLE IF EXISTS employees;

CREATE TABLE accounts (
    id      INT PRIMARY KEY,
    name    VARCHAR(50) NOT NULL,
    balance DECIMAL(10, 2) NOT NULL
);

CREATE TABLE employees (
    id   INT PRIMARY KEY,
    name VARCHAR(50) NOT NULL,
    age  INT NOT NULL
);

INSERT INTO accounts (id, name, balance) VALUES
    (1, 'Alice', 1000.00),
    (2, 'Bob',   500.00);

INSERT INTO employees (id, name, age) VALUES
    (1, 'Anna',  30),
    (2, 'Ivan',  28),
    (3, 'Olga',  22);
