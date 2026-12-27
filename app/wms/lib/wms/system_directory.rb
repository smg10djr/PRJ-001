module Wms
  module SystemDirectory
    module_function

    def department(code, name, parent, enabled)
      raise ServiceError, "FIELDS" unless /\A[A-Z0-9_]{1,32}\z/.match?(code)
      if parent
        valid = Sql.value("SELECT 1 FROM sys_department WHERE code=? AND enabled=1", parent)
        raise ServiceError, "DEPARTMENT" unless valid
        cycle = Sql.value(<<~SQL, parent, code)
          WITH RECURSIVE chain(code,parent) AS (
            SELECT code,parent FROM sys_department WHERE code=?
            UNION SELECT d.code,d.parent FROM sys_department d JOIN chain c ON d.code=c.parent
          ) SELECT 1 FROM chain WHERE code=?
        SQL
        raise ServiceError, "CYCLE" if cycle
      end
      if enabled.zero? && (Sql.value("SELECT 1 FROM sys_staff WHERE department=?", code) ||
                           Sql.value("SELECT 1 FROM sys_department WHERE parent=? AND enabled=1", code))
        raise ServiceError, "DEPT_USED"
      end
      Sql.run(<<~SQL, code, name, parent, enabled)
        INSERT INTO sys_department(code,name,parent,enabled) VALUES(?,?,?,?)
        ON CONFLICT(code) DO UPDATE SET name=excluded.name,parent=excluded.parent,enabled=excluded.enabled
      SQL
      code
    end

    def staff(id, department)
      if department.present?
        raise ServiceError, "DEPARTMENT" unless Sql.value("SELECT 1 FROM sys_department WHERE code=? AND enabled=1", department)
        Sql.run("INSERT INTO sys_staff VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET department=excluded.department", id, department)
      else
        Sql.run("DELETE FROM sys_staff WHERE user_id=?", id)
      end
    end

    def notice(id, title, body, enabled, actor)
      raise ServiceError, "FIELDS" unless body.is_a?(String) && body.present? && body.size <= 4000
      now = Clock.now_ms
      return Sql.insert("sys_notice", title: title, body: body.strip, enabled: enabled, editor: actor, changed_at: now) unless id

      n = Sql.run("UPDATE sys_notice SET title=?,body=?,enabled=?,editor=?,changed_at=? WHERE id=?", title, body.strip, enabled, actor, now, id)
      raise ServiceError, "NOT_FOUND" unless n == 1
      id
    end

    def published
      return [] unless Sql.conn.table_exists?("sys_notice")
      Sql.all("SELECT title,body,changed_at FROM sys_notice WHERE enabled=1 ORDER BY changed_at DESC,id DESC")
    end
  end
end
