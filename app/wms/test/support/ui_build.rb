# `bin/rails test` does not run test:prepare, so the Tailwind/daisyUI build (git-ignored) would be missing in a clean
# checkout or CI, and a build made before a view or component was added would lack its classes. Build when the output is
# missing or older than a source that Tailwind scans. Same command as `bin/rails tailwindcss:build`.
module UiBuild
  OUTPUT = Rails.root.join("app/assets/builds/tailwind.css")
  SOURCES = %w[app/views app/components app/assets/tailwind app/javascript].freeze

  def self.stale?
    return true unless OUTPUT.exist?

    built = OUTPUT.mtime
    SOURCES.any? { |dir| Dir[Rails.root.join(dir, "**", "*").to_s].any? { |f| File.file?(f) && File.mtime(f) > built } }
  end

  def self.ensure!
    return unless stale?

    command = Tailwindcss::Commands.compile_command(silent: true)
    system(Tailwindcss::Commands.command_env(verbose: false), *command, exception: true)
  end
end
UiBuild.ensure!
