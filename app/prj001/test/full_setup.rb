require_relative "full_lab"
require_relative "lab_schema"
module FullSetup
  include LabSchema
  def boot_lab
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007].each{|f|sql(f)}
    refresh_models
    @lab=FullLab.new
  end
  def refresh_models
    [BusinessEngine::ArrivalLine,BusinessEngine::Inspection,BusinessEngine::InboundOrder,BusinessEngine::Party,BusinessEngine::Location,BusinessEngine::Product,BusinessEngine::Warehouse,BusinessEngine::Lot].each(&:reset_column_information)
  end
end
