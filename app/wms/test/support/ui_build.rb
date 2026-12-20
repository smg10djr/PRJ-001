# `bin/rails test` does not run test:prepare, so the Tailwind/daisyUI build (git-ignored) would be missing in a
# clean checkout or CI. Build it once when absent. Same command as `bin/rails tailwindcss:build`.
module UiBuild
  OUTPUT = Rails.root.join("app/assets/builds/tailwind.css")

  def self.ensure!
    return if OUTPUT.exist?

    command = Tailwindcss::Commands.compile_command(silent: true)
    system(Tailwindcss::Commands.command_env(verbose: false), *command, exception: true)
  end
end
UiBuild.ensure!
