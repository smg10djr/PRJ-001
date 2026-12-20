# Top bar of the screens: who is logged in and a logout button (POST with CSRF token).
class UserBarComponent < ApplicationComponent
  def initialize(subject:, logout_path:, links: [])
    super()
    @links = links
    @subject = subject
    @logout_path = logout_path
  end

  attr_reader :subject, :logout_path, :links
end
