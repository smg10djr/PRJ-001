# Dev and demo login form. Shows one message for every failure so it cannot tell which check failed.
class LoginFormComponent < ApplicationComponent
  def initialize(action:, failed: false)
    super()
    @action = action
    @failed = failed
  end

  attr_reader :action, :failed
end
