# Run from any directory with the project's Ruby dependencies.
# Keep test groups isolated because their database fixtures differ.
require "rbconfig"

Dir.chdir(File.expand_path("..",__dir__)) do
  tests=%w[test/a7_test.rb test/precision_test.rb ../labs/be007/reservation_test.rb
           ../labs/p03_04/integrity_test.rb ../labs/review_p05_chatgpt/recheck.rb test/p06_test.rb]
  tests.each do |file|
    puts "Running #{file}"
    abort "FAIL #{file}" unless system(RbConfig.ruby,"-Eutf-8:utf-8","-rbundler/setup",file,"--seed","1234")
  end
  puts "PASS P06 SQLite (#{tests.size} groups)"
end
