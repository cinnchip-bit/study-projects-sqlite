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
