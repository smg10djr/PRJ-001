require "active_support/file_update_checker"

# UI-PERF-01: the development check for changed files, run on every request. Rails joins all directories and extensions
# into one "{dir,dir}/**/*.{ext,ext}" pattern, which Ruby expands into one directory walk per pair: 7 asset directories x
# 54 extensions took 0.3 to 0.8 s on Windows. One pattern per directory finds the same files in about 15 ms.
# Both methods are private in Rails 8.0.2; test/lib/wms/directory_file_checker_test.rb guards the result.
class DirectoryFileChecker < ActiveSupport::FileUpdateChecker
  private

  def compile_glob(directories)
    directories.freeze
    directories.map { |directory, extensions| "#{directory}/**/*#{compile_ext(extensions)}" }
  end

  def watched
    @watched || (@files.select { |file| File.exist?(file) } + Dir.glob(@glob)).uniq
  end
end
