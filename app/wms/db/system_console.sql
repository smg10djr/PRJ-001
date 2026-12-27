CREATE TABLE sys_department (
 code TEXT PRIMARY KEY, name TEXT NOT NULL, parent TEXT REFERENCES sys_department(code),
 enabled INTEGER NOT NULL CHECK(enabled IN (0,1)), CHECK(parent IS NULL OR code <> parent)
) STRICT;
CREATE TABLE sys_staff (
 user_id INTEGER PRIMARY KEY REFERENCES wms_user, department TEXT NOT NULL REFERENCES sys_department(code)
) STRICT;
CREATE INDEX sys_staff_department ON sys_staff(department);
CREATE TABLE sys_notice (
 id INTEGER PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL, enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
 editor INTEGER NOT NULL REFERENCES wms_user, changed_at INTEGER NOT NULL
) STRICT;
