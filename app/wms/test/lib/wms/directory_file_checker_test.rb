require "test_helper"
require "tmpdir"
require Rails.root.join("config/directory_file_checker").to_s

# UI-PERF-01: watches the same files as the Rails checker and still notices an edit, a new file and a deleted file.
class DirectoryFileCheckerTest < ActiveSupport::TestCase
  setup do
    @root = Dir.mktmpdir
    %w[a/x.css a/deep/y.js a/skip.md b/z.js].each { |name| write(name) }
    @dirs = { "#{@root}/a" => %w[css js], "#{@root}/b" => %w[js css], "#{@root}/none" => %w[js] }
  end

  teardown { FileUtils.remove_entry(@root) }

  test "finds the same files as the Rails checker" do
    [@dirs, { "#{@root}/a" => [] }, Rails.application.config.assets.paths.to_h { |path| [path.to_s, Mime::EXTENSION_LOOKUP.map(&:first)] }].each do |dirs|
      ours, rails = [DirectoryFileChecker, ActiveSupport::FileUpdateChecker].map { |type| type.new([], dirs) {}.send(:watched).sort }
      assert_equal rails, ours
      assert_predicate ours, :any?
    end
  end

  test "runs the block after an edit, a new file and a deleted file only" do
    runs = 0
    checker = DirectoryFileChecker.new([], @dirs) { runs += 1 }
    refute checker.execute_if_updated
    write("a/skip.md", 5)
    refute checker.execute_if_updated
    write("a/deep/y.js", 5)
    assert checker.execute_if_updated
    write("b/new.css")
    assert checker.execute_if_updated
    File.delete("#{@root}/b/new.css")
    assert checker.execute_if_updated
    refute checker.execute_if_updated
    assert_equal 3, runs
  end

  test "watches single files without a directory" do
    checker = DirectoryFileChecker.new(["#{@root}/a/skip.md"]) {}
    refute checker.updated?
    write("a/skip.md", 5)
    assert checker.updated?
  end

  private

  # Files are dated in the past; `newer` moves the date forward, still before now.
  def write(name, newer = 0)
    path = "#{@root}/#{name}"
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "x")
    File.utime(Time.now, Time.now - 100 + newer, path)
  end
end
