"""Из каталога с projects.sql и queries.sql запустите python3 test.py. Записи только в памяти."""
from pathlib import Path
import sqlite3
db = sqlite3.connect(':memory:')
db.executescript(Path('projects.sql').read_text(encoding='utf8'))
db.executescript(Path('queries.sql').read_text(encoding='utf8'))
q = db.execute
checks = [
 ("UPDATE tasks SET student_id=8 WHERE task_id=1", 'FOREIGN KEY'),
 ("INSERT INTO members VALUES(1,1,'Автор')", 'UNIQUE'),
 ("UPDATE tasks SET priority=4 WHERE task_id=1", 'CHECK'),
 ("UPDATE tasks SET status='Готова' WHERE task_id=3", 'CHECK'),
 ("UPDATE tasks SET closed_on='2026-12-15' WHERE task_id=3", 'CHECK'),
 ("INSERT INTO tasks(project_id,student_id,title,due_on) VALUES(1,1,'Тест','2027-01-01')",'Дата задачи'),
 ("UPDATE tasks SET due_on='2026-12-21' WHERE task_id=1",'Проверьте'),
 ("UPDATE projects SET deadline='2026-12-01' WHERE project_id=1",'Новый период'),
 ("INSERT INTO work_logs VALUES(20,1,'2026-10-15',30,'Тест')",'Запись'),
 ("UPDATE work_logs SET minutes=0 WHERE log_id=1",'CHECK'),
 ("DELETE FROM members WHERE project_id=1 AND student_id=2",'FOREIGN KEY'),
 ("UPDATE tasks SET due_on='2026-11-31' WHERE task_id=3",'CHECK'),
 ("UPDATE work_logs SET worked_on='2026-09-01' WHERE log_id=1",'Запись'),
 ("UPDATE tasks SET closed_on='2026-10-12' WHERE task_id=1",'Проверьте')]
for i,(cmd, expected) in enumerate(checks,1):
    q("SAVEPOINT test")
    try:
        q(cmd)
    except sqlite3.IntegrityError as e:
        assert expected in str(e), (expected,str(e))
        print(i,'OK',str(e))
    else:
        raise AssertionError(cmd)
    finally:
        q("ROLLBACK TO test")
        q("RELEASE test")
assert q("SELECT total,done,percent_done,minutes FROM v_progress ORDER BY project_id").fetchall()==[(4,2,50.,345),(5,2,40.,315),(3,3,100.,300),(4,1,25.,180),(0,0,None,0)]
assert q("SELECT task_id FROM v_task_list WHERE due_on<'2026-12-15' AND status<>'Готова' ORDER BY due_on").fetchall()==[(3,),(14,),(7,)]
assert q("SELECT sum(minutes) FROM work_logs").fetchone()==(1140,)
assert q("PRAGMA foreign_key_check").fetchall()==[]
assert q("PRAGMA integrity_check").fetchone()==('ok',)
q("SAVEPOINT finish")
q("UPDATE tasks SET status='Готова',closed_on='2026-12-15' WHERE task_id=3")
assert q("SELECT percent_done FROM v_progress WHERE project_id=1").fetchone()==(75.,)
q("ROLLBACK TO finish")
q("RELEASE finish")
assert q("SELECT percent_done FROM v_progress WHERE project_id=1").fetchone()==(50.,)
print('SQLite', sqlite3.sqlite_version, 'Все проверки пройдены.')
