-- Учёт учебных проектов и задач.
-- SQLite 3.46 или новее. Выполняйте один раз в НОВОЙ пустой базе.
-- Mac: sqlite3 -bail -header -column demo.db < projects.sql
-- Для готовой базы: sqlite3 -bail -header -column projects.db < queries.sql
-- В каждом новом соединении включайте внешние ключи до BEGIN.
PRAGMA foreign_keys = ON;
BEGIN IMMEDIATE;

-- 1. Справочники и проекты
CREATE TABLE teachers (
    teacher_id INTEGER PRIMARY KEY,
    full_name TEXT NOT NULL CHECK (length(trim(full_name)) > 0),
    email TEXT NOT NULL UNIQUE COLLATE NOCASE
) STRICT;

CREATE TABLE courses (
    course_id INTEGER PRIMARY KEY,
    title TEXT NOT NULL UNIQUE CHECK (length(trim(title)) > 0)
) STRICT;

CREATE TABLE students (
    student_id INTEGER PRIMARY KEY,
    record_no TEXT NOT NULL UNIQUE CHECK (length(trim(record_no)) > 0),
    full_name TEXT NOT NULL CHECK (length(trim(full_name)) > 0),
    group_code TEXT NOT NULL CHECK (length(trim(group_code)) > 0)
) STRICT;

CREATE TABLE projects (
    project_id INTEGER PRIMARY KEY,
    course_id INTEGER NOT NULL REFERENCES courses,
    teacher_id INTEGER NOT NULL REFERENCES teachers,
    title TEXT NOT NULL CHECK (length(trim(title)) > 0),
    starts_on TEXT NOT NULL CHECK (date(starts_on,'+0 days') IS starts_on),
    deadline TEXT NOT NULL CHECK (date(deadline,'+0 days') IS deadline),
    CHECK (starts_on <= deadline),
    UNIQUE (course_id, title, starts_on)
) STRICT;

-- 2. Студент может участвовать в нескольких проектах.
CREATE TABLE members (
    project_id INTEGER NOT NULL REFERENCES projects,
    student_id INTEGER NOT NULL REFERENCES students,
    role TEXT NOT NULL CHECK (length(trim(role)) > 0),
    PRIMARY KEY (project_id, student_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE tasks (
    task_id INTEGER PRIMARY KEY,
    project_id INTEGER NOT NULL,
    student_id INTEGER NOT NULL,
    title TEXT NOT NULL CHECK (length(trim(title)) > 0),
    status TEXT NOT NULL DEFAULT 'Новая'
        CHECK (status IN ('Новая','В работе','На проверке','Готова')),
    priority INTEGER NOT NULL DEFAULT 2 CHECK (priority BETWEEN 1 AND 3),
    due_on TEXT NOT NULL CHECK (date(due_on,'+0 days') IS due_on),
    closed_on TEXT CHECK (closed_on IS NULL OR date(closed_on,'+0 days') IS closed_on),
    CHECK ((status = 'Готова') = (closed_on IS NOT NULL)),
    FOREIGN KEY (project_id, student_id) REFERENCES members(project_id, student_id)
) STRICT;

-- Время учитывается по задаче. При смене исполнителя оно остаётся у задачи.
CREATE TABLE work_logs (
    log_id INTEGER PRIMARY KEY,
    task_id INTEGER NOT NULL REFERENCES tasks,
    worked_on TEXT NOT NULL CHECK (date(worked_on,'+0 days') IS worked_on),
    minutes INTEGER NOT NULL CHECK (minutes BETWEEN 1 AND 1440),
    note TEXT NOT NULL CHECK (length(trim(note)) > 0)
) STRICT;

CREATE INDEX idx_members_student ON members(student_id);
CREATE INDEX idx_projects_teacher ON projects(teacher_id);
CREATE INDEX idx_tasks_member ON tasks(project_id, student_id);
CREATE INDEX idx_open_due ON tasks(due_on) WHERE status <> 'Готова';
CREATE INDEX idx_logs_task ON work_logs(task_id, worked_on);

-- 3. Межтабличные проверки. Фактическое закрытие может быть позже срока.
CREATE TRIGGER task_insert BEFORE INSERT ON tasks
WHEN EXISTS (SELECT 1 FROM projects p WHERE p.project_id = NEW.project_id
    AND (NEW.due_on NOT BETWEEN p.starts_on AND p.deadline OR NEW.closed_on < p.starts_on))
BEGIN
    SELECT RAISE(ABORT,'Дата задачи вне допустимого периода');
END;

CREATE TRIGGER task_update BEFORE UPDATE OF project_id, due_on, closed_on ON tasks
WHEN EXISTS (SELECT 1 FROM projects p WHERE p.project_id = NEW.project_id
    AND (NEW.due_on NOT BETWEEN p.starts_on AND p.deadline OR NEW.closed_on < p.starts_on))
  OR EXISTS (SELECT 1 FROM work_logs w JOIN projects p ON p.project_id = NEW.project_id
    WHERE w.task_id = OLD.task_id AND (w.worked_on < p.starts_on OR w.worked_on > NEW.closed_on))
BEGIN
    SELECT RAISE(ABORT,'Проверьте период проекта и даты работ');
END;

CREATE TRIGGER project_update BEFORE UPDATE OF starts_on, deadline ON projects
WHEN EXISTS (SELECT 1 FROM tasks t LEFT JOIN work_logs w ON w.task_id = t.task_id
    WHERE t.project_id = OLD.project_id AND (t.due_on NOT BETWEEN NEW.starts_on AND NEW.deadline
       OR t.closed_on < NEW.starts_on OR w.worked_on < NEW.starts_on))
BEGIN
    SELECT RAISE(ABORT,'Новый период противоречит задачам или журналу');
END;

CREATE TRIGGER log_insert BEFORE INSERT ON work_logs
WHEN EXISTS (SELECT 1 FROM tasks t JOIN projects p USING(project_id)
    WHERE t.task_id = NEW.task_id AND (NEW.worked_on < p.starts_on OR NEW.worked_on > t.closed_on))
BEGIN
    SELECT RAISE(ABORT,'Запись до старта или после закрытия');
END;

CREATE TRIGGER log_update BEFORE UPDATE OF task_id, worked_on ON work_logs
WHEN EXISTS (SELECT 1 FROM tasks t JOIN projects p USING(project_id)
    WHERE t.task_id = NEW.task_id AND (NEW.worked_on < p.starts_on OR NEW.worked_on > t.closed_on))
BEGIN
    SELECT RAISE(ABORT,'Запись до старта или после закрытия');
END;

-- 4. Представления. Сначала сворачиваем журнал до одной строки на задачу.
CREATE VIEW v_task_list AS
SELECT t.*, p.title AS project, s.full_name AS student,
       coalesce(w.spent,0) AS spent
FROM tasks t JOIN projects p USING(project_id)
JOIN students s USING(student_id)
LEFT JOIN (SELECT task_id, sum(minutes) AS spent
           FROM work_logs GROUP BY task_id) w USING(task_id);

CREATE VIEW v_progress AS
SELECT p.project_id, p.title, count(t.task_id) AS total,
       count(*) FILTER (WHERE t.status='Готова') AS done,
       round(100.0 * count(*) FILTER (WHERE t.status='Готова')
             / nullif(count(t.task_id),0),1) AS percent_done,
       coalesce(sum(t.spent),0) AS minutes
FROM projects p LEFT JOIN v_task_list t USING(project_id)
GROUP BY p.project_id, p.title;

CREATE VIEW v_overdue AS
SELECT task_id, project, title, student, due_on, priority,
       CAST(julianday(date('now','localtime'))-julianday(due_on) AS INTEGER) AS days_late
FROM v_task_list WHERE status <> 'Готова' AND due_on < date('now','localtime');

-- 5. Учебные данные. Состояние на конец 15 декабря 2026 г.
INSERT INTO teachers VALUES
 (1,'Анна Михайлова','am@example.org'),(2,'Павел Денисов','pd@example.org'),
 (3,'Мария Котова','mk@example.org');
INSERT INTO courses VALUES
 (1,'Формализованные модели данных'),(2,'Веб-разработка'),(3,'Программирование на Java');
INSERT INTO students VALUES
 (1,'S001','Илья Орлов','ИКБО-11-25'),(2,'S002','Вера Белова','ИКБО-11-25'),
 (3,'S003','Олег Серов','ИКБО-11-25'),(4,'S004','Ева Волкова','ИКБО-11-25'),
 (5,'S005','Иван Носов','ИКБО-12-25'),(6,'S006','Софья Миронова','ИКБО-12-25'),
 (7,'S007','Марк Фомин','ИКБО-12-25'),(8,'S008','Антон Крылов','ИКБО-12-25');
INSERT INTO projects VALUES
 (1,1,1,'Электронная библиотека','2026-10-01','2026-12-20'),
 (2,2,2,'Сайт кафедры','2026-10-10','2026-12-22'),
 (3,3,3,'Чат группы','2026-10-15','2026-12-12'),
 (4,1,1,'Расписание занятий','2026-11-01','2026-12-25'),
 (5,2,2,'Карта кампуса','2026-12-14','2027-01-20');
INSERT INTO members VALUES
 (1,1,'Аналитик'),(1,2,'Разработчик'),(1,3,'Тестировщик'),
 (2,2,'Верстальщик'),(2,4,'Дизайнер'),(2,5,'Редактор'),
 (3,1,'Разработчик'),(3,6,'Тестировщик'),
 (4,3,'Аналитик'),(4,5,'Разработчик'),(4,7,'Тестировщик'),(5,4,'Дизайнер');
INSERT INTO tasks VALUES
 (1,1,1,'Собрать требования','Готова',3,'2026-10-15','2026-10-14'),
 (2,1,2,'Создать таблицы','Готова',3,'2026-11-10','2026-11-12'),
 (3,1,3,'Проверить возврат книг','В работе',3,'2026-12-10',NULL),
 (4,1,2,'Описать установку','Новая',1,'2026-12-19',NULL),
 (5,2,4,'Нарисовать макет','Готова',3,'2026-11-05','2026-11-05'),
 (6,2,2,'Сверстать главную','Готова',3,'2026-11-28','2026-11-26'),
 (7,2,5,'Собрать новости','На проверке',2,'2026-12-14',NULL),
 (8,2,2,'Настроить навигацию','В работе',2,'2026-12-15',NULL),
 (9,2,4,'Подготовить иконки','Новая',1,'2026-12-21',NULL),
 (10,3,1,'Описать сообщения','Готова',2,'2026-11-10','2026-11-09'),
 (11,3,1,'Реализовать отправку','Готова',3,'2026-11-28','2026-11-27'),
 (12,3,6,'Проверить доставку','Готова',3,'2026-12-10','2026-12-10'),
 (13,4,3,'Собрать сетку пар','Готова',2,'2026-11-20','2026-11-18'),
 (14,4,5,'Импортировать группы','В работе',3,'2026-12-12',NULL),
 (15,4,7,'Проверить пересечения','Новая',3,'2026-12-20',NULL),
 (16,4,3,'Составить инструкцию','Новая',1,'2026-12-24',NULL);
INSERT INTO work_logs VALUES
 (1,1,'2026-10-10',60,'Опрос читателей'),(2,1,'2026-10-14',30,'Сверка списка'),
 (3,2,'2026-11-06',120,'Таблицы'),(4,2,'2026-11-12',60,'Ключи'),
 (5,3,'2026-12-09',45,'Позитивный тест'),(6,3,'2026-12-13',30,'Повторный возврат'),
 (7,5,'2026-11-03',90,'Макет'),(8,6,'2026-11-25',150,'Вёрстка'),
 (9,7,'2026-12-13',40,'Правка текста'),(10,8,'2026-12-15',35,'Меню'),
 (11,10,'2026-11-07',70,'Формат'),(12,11,'2026-11-25',180,'Отправка'),
 (13,12,'2026-12-10',50,'Доставка'),(14,13,'2026-11-18',60,'Пары'),
 (15,14,'2026-12-11',90,'Чтение CSV'),(16,14,'2026-12-14',30,'Повторные строки');
COMMIT;

-- Запуск на заполненной базе: sqlite3 -header -column projects.db < queries.sql
PRAGMA foreign_keys = ON;
-- 1. Итоги по всем проектам, включая проекты без задач.
SELECT * FROM v_progress ORDER BY project_id;

-- 2. Просрочка на фиксированную дату для сверки с отчётом.
-- Срок в сам контрольный день ещё не истёк. Срез применим к указанному набору.
WITH params(d) AS (VALUES ('2026-12-15'))
SELECT task_id, title, student, due_on,
       CAST(julianday(d)-julianday(due_on) AS INTEGER) AS days_late
FROM v_task_list CROSS JOIN params
WHERE status <> 'Готова' AND due_on < d
ORDER BY days_late DESC, task_id;

-- 3. Текущая просрочка зависит от календаря компьютера.
SELECT * FROM v_overdue ORDER BY priority DESC, due_on, task_id;

-- 4. Состав команды (измените 1 для другого проекта).
SELECT s.full_name, s.group_code, m.role
FROM members m JOIN students s USING(student_id)
WHERE m.project_id=1 ORDER BY m.student_id;

-- 5. Нагрузка всех студентов, включая тех, у кого нет поручений.
SELECT s.full_name, count(t.task_id) AS total,
       count(*) FILTER (WHERE t.status <> 'Готова') AS active,
       count(*) FILTER (WHERE t.status <> 'Готова' AND priority=3) AS urgent
FROM students s LEFT JOIN tasks t USING(student_id)
GROUP BY s.student_id ORDER BY active DESC, s.student_id;

-- 6. Задачи, сданные с опозданием. В текущую просрочку они не входят.
SELECT project, title, due_on, closed_on FROM v_task_list
WHERE closed_on > due_on ORDER BY task_id;

-- 7. Кто отвечает за проекты по дисциплинам?
SELECT c.title AS course, p.title AS project, h.full_name AS teacher, p.deadline
FROM projects p JOIN courses c USING(course_id) JOIN teachers h USING(teacher_id)
ORDER BY c.title, p.deadline;

-- 8. Проекты без поставленных задач.
SELECT title FROM projects p
WHERE NOT EXISTS (SELECT 1 FROM tasks t WHERE t.project_id=p.project_id);

-- 9. Задачи с суммой трудозатрат от двух часов.
SELECT t.title, sum(w.minutes) AS spent
FROM tasks t JOIN work_logs w USING(task_id)
GROUP BY t.task_id HAVING sum(w.minutes)>=120
ORDER BY spent DESC, t.task_id;

-- 10. Ближайшая незакрытая задача в каждом активном проекте.
WITH ranked AS (
 SELECT project, title, due_on, project_id,
        row_number() OVER (PARTITION BY project_id ORDER BY due_on, priority DESC, task_id) AS rn
 FROM v_task_list WHERE status <> 'Готова'
)
SELECT project, title, due_on FROM ranked WHERE rn=1 ORDER BY project_id;

-- 11. Карточка одного студента в разных проектах.
SELECT project, title, status, priority, due_on, spent FROM v_task_list
WHERE student_id=2 ORDER BY due_on, task_id;

-- 12. Пример добавления, изменения и удаления без изменения исходных данных.
SAVEPOINT demo;
INSERT INTO tasks(project_id,student_id,title,due_on)
VALUES (5,4,'Согласовать легенду карты','2026-12-21');
UPDATE tasks SET status='В работе' WHERE task_id=last_insert_rowid();
SELECT task_id, title, status FROM tasks WHERE task_id=last_insert_rowid();
DELETE FROM tasks WHERE task_id=last_insert_rowid();
ROLLBACK TO demo;
RELEASE demo;

-- При исправной базе первый вызов ничего не вернёт, второй вернёт ok.
PRAGMA foreign_key_check;
PRAGMA integrity_check;
