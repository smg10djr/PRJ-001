# Only for a NEW, isolated lab schema prepared with 01/02/03_masters/07/10.
require_relative "ship_lab"
db=ActiveRecord::Base.connection
abort "Oracle test lab only" unless Rails.env.test? && db.adapter_name.downcase.include?("oracle") &&
  db.select_value("SELECT USER FROM dual").to_s.upcase=="PRJ001_BE_LAB" &&
  db.select_value("SELECT SYS_CONTEXT('USERENV','CURRENT_SCHEMA') FROM dual").to_s.upcase=="PRJ001_BE_LAB"
abort "Requires an unused lab" if BusinessEngine::CommandReceipt.exists? || BusinessEngine::BeDocRequest.exists?
Object.new.extend(ShipLab).exercise_ship
