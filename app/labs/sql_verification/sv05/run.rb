# SV-05 SQLite suite entry (harness id sv05): STALE_SCOPE counterexamples, detection-time matrix, control-key prototype, leg diagnostics.
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/run.rb --seed 1234
require_relative "stale_scope_test"
require_relative "detection_matrix_test"
require_relative "ctrl_key_test"
require_relative "leg_scenarios_test"
