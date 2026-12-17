module Wms
  # Builds the engine's SQLite tables from the approved DDL in app/prj001/db. This is the same file
  # list and order as app/prj001/test/full_setup.rb. Rails migrations are not used (CLAUDE.md:
  # permanent schema changes need an ADR and approval), and these files are only read here.
  module EngineSchema
    DIR = Rails.root.join("..", "prj001", "db").freeze
    FILES = %w[01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence 16_auth].freeze

    def self.load!(connection = ActiveRecord::Base.connection)
      raise "SQLite only" unless connection.adapter_name == "SQLite"

      FILES.each do |name|
        connection.raw_connection.execute_batch(File.read(DIR.join("#{name}.sql"), encoding: "UTF-8"))
      end
      reset_models!
    end

    def self.empty?(connection = ActiveRecord::Base.connection)
      connection.tables.empty?
    end

    # The engine's model classes are created once at load time and cache their columns.
    def self.reset_models!
      BusinessEngine.constants.map { |name| BusinessEngine.const_get(name) }
        .select { |const| const.is_a?(Class) && const < ActiveRecord::Base }
        .each(&:reset_column_information)
    end
  end
end
