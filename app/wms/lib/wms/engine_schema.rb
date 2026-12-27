module Wms
  # app/prj001/db 에 있는 승인된 DDL 로 엔진의 SQLite 테이블을 생성한다.
  # 파일 목록과 순서는 app/prj001/test/full_setup.rb 와 동일하다. 17_llm_proposal(ADR-DEV-025)과 18_master_data(ADR-DEV-034)만 WMS 서비스 전용으로 더한다.
  # Rails 마이그레이션은 사용하지 않는다 (CLAUDE.md: 영구적인 스키마 변경에는 ADR 과 승인이 필요).
  # 여기서는 해당 SQL 파일을 읽기만 하며 수정하지 않는다.
  module EngineSchema
    # DDL 파일이 있는 디렉터리 (Rails 루트 기준 ../prj001/db).
    DIR = Rails.root.join("..", "prj001", "db").freeze
    # 실행할 DDL 파일 이름(확장자 제외). 의존 관계 때문에 순서를 반드시 지켜야 한다.
    FILES = %w[01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence 16_auth
               17_llm_proposal 18_master_data].freeze

    # 모든 DDL 파일을 순서대로 실행하여 스키마를 만든다. SQLite 연결에서만 동작한다.
    def self.load!(connection = ActiveRecord::Base.connection)
      raise "SQLite only" unless connection.adapter_name == "SQLite"

      FILES.each do |name|
        # 한 파일에 여러 SQL 문이 들어 있으므로 execute_batch 로 한 번에 실행한다.
        connection.raw_connection.execute_batch(File.read(DIR.join("#{name}.sql"), encoding: "UTF-8"))
      end
      connection.raw_connection.execute_batch(SystemInstall.ddl)
      # 테이블이 새로 생겼으므로 엔진 모델이 캐시한 컬럼 정보를 초기화한다.
      reset_models!
    end

    # 데이터베이스에 테이블이 하나도 없으면 true (스키마 적재가 필요한 상태).
    def self.empty?(connection = ActiveRecord::Base.connection)
      connection.tables.empty?
    end

    # 엔진의 모델 클래스는 로드 시점에 한 번 만들어지고 컬럼 정보를 캐시한다.
    # 스키마 적재 후 BusinessEngine 아래의 모든 ActiveRecord 모델의 컬럼 정보를 다시 읽도록 초기화한다.
    def self.reset_models!
      BusinessEngine.constants.map { |name| BusinessEngine.const_get(name) }
        .select { |const| const.is_a?(Class) && const < ActiveRecord::Base }
        .each(&:reset_column_information)
    end
  end
end
