require "test_helper"

# IN04-S04 and S06: the empty layout renders, CSS and JS assets answer, and the existing routes are unchanged.
# A probe route exists only inside these tests (with_routing); the application routes get no new entry.
class UiStackTest < ActionDispatch::IntegrationTest
  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze

  class ProbeController < ApplicationController
    def show
      render inline: "<h1>probe</h1>", layout: "application"
    end
  end

  test "S04 layout renders with stylesheet and importmap tags" do
    with_routing do |set|
      set.draw { get "/__probe", to: "ui_stack_test/probe#show" }
      get "/__probe", headers: MODERN
    end
    assert_response :success
    assert_select "html[lang=ko]"
    assert_select "link[rel=stylesheet][href*='/assets/tailwind']"
    assert_select "script[type=importmap]"
    assert_select "h1", "probe"
  end

  test "S04 stylesheet and javascript assets answer, and CSS carries daisyUI" do
    css_href = Rails.application.assets.load_path.find("tailwind.css")
    assert css_href, "tailwind.css must be built (bin/rails tailwindcss:build)"
    get "/assets/#{css_href.digested_path}"
    assert_response :success
    assert_includes response.body, ".btn", "daisyUI component classes missing from the build"

    %w[application.js turbo.min.js stimulus.min.js controllers/index.js].each do |name|
      asset = Rails.application.assets.load_path.find(name)
      assert asset, "#{name} not found"
      get "/assets/#{asset.digested_path}"
      assert_response :success, name
    end
  end

  test "S06 existing routes are exactly the ones before the UI stack" do
    routes = Rails.application.routes.routes.map { |r| "#{r.verb} #{r.path.spec}" }
    api = routes.select { |r| r.include?("/api/v1/") }
    # 9 before the UI stack (8 POST, 1 GET). P09-04 stage 2 adds the three approved read paths (Q1-A): 4 GET in all.
    # LLM-01 (ADR-DEV-025) adds the two approved proposal paths, one POST and one GET.
    # LLM-03 adds the five read paths of the MCP tools, all GET.
    # LLM-04 adds three proposal paths (POST) and three candidate paths (GET) for the other inbound commands.
    # P09-05 (ADR-DEV-031) adds the eleven putaway, outbound and hold paths, all POST.
    # OPS-02 adds the work brief read.
    # ONT-06 adds the map and the query of the ontology, both GET.
    assert_equal 39, api.size
    assert_equal 23, api.count { |r| r.start_with?("POST ") }
    assert_equal 16, api.count { |r| r.start_with?("GET ") }
    assert_includes routes.map { |r| r.sub(/\(\.:format\)/, "") }, "GET /up"
  end
end
