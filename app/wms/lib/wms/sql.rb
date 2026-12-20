module Wms
  # 공유 Active Record 연결 위에서 동작하는 바인딩 파라미터 방식의 작은 SQL 헬퍼 모음.
  # 엔진이 쓰는 것과 같은 연결이므로 감사(audit) 행이 엔진의 트랜잭션에 함께 포함된다.
  # 값을 문자열에 직접 끼워 넣지 않는다 (SQL 인젝션 방지).
  module Sql
    module_function

    # 현재 공유 DB 연결.
    def conn = ActiveRecord::Base.connection

    # "?" 자리표시자가 있는 SQL 에 값을 안전하게 바인딩(이스케이프)한 SQL 문자열을 만든다.
    def bind(text, binds) = ActiveRecord::Base.sanitize_sql_array([text, *binds])

    # 첫 번째 행을 심볼 키 해시로 반환한다. 결과가 없으면 nil.
    def one(text, *binds) = conn.select_one(bind(text, binds))&.symbolize_keys

    # 모든 행을 심볼 키 해시의 배열로 반환한다.
    def all(text, *binds) = conn.select_all(bind(text, binds)).map(&:symbolize_keys)

    # 첫 번째 행의 첫 번째 컬럼 값 하나를 반환한다. 결과가 없으면 nil.
    def value(text, *binds) = conn.select_value(bind(text, binds))

    # UPDATE/DELETE 등 변경 SQL 을 실행하고 영향받은 행 수를 반환한다.
    def run(text, *binds) = conn.exec_update(bind(text, binds))

    # table 에 row(컬럼 => 값 해시) 한 건을 INSERT 하고 새로 생성된 행의 번호를 반환한다.
    # SQLite 는 rowid(last_insert_rowid), PostgreSQL 은 IDENTITY 기본 키를 RETURNING 으로 받는다(P07, db_pg/16_auth.sql).
    # 값은 바인딩 처리되지만 테이블명과 컬럼명은 그대로 SQL 에 들어가므로, 호출자는 코드에 고정된 이름만 넘겨야 한다.
    def insert(table, row)
      cols = row.keys
      text = "INSERT INTO #{table}(#{cols.join(',')}) VALUES(#{(['?'] * cols.size).join(',')})"
      return conn.select_value(bind("#{text} RETURNING #{conn.primary_key(table)}", row.values)).to_i if conn.adapter_name == "PostgreSQL"

      conn.exec_update(bind(text, row.values))
      # uncached: exec_update does not clear Active Record's query cache, so a cached SELECT would return the id of the
      # previous INSERT inside a cache scope (rails runner, P09-04 review R-06).
      conn.uncached { conn.select_value("SELECT last_insert_rowid()").to_i }
    end
  end
end
