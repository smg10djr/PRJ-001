require_relative "application_system_test_case"

class SystemConsoleTest < ApplicationSystemTestCase
  include WmsTestDatabase

  setup do
    secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: secret,
                  account_admins: [[Wms::DevLogin::ISSUER, "demo-admin"]])
    Ui::SessionsController::ATTEMPT_STORE.clear
    visit "/ui/login"
    if page.current_path == "/ui"
      find('summary[aria-label="사용자 메뉴"]').click
      click_button "로그아웃"
      assert_current_path "/ui/login"
    end
    fill_in "subject", with: "demo-admin"
    fill_in "dev_secret", with: secret
    click_button "로그인"
    assert_current_path "/ui"
    page.execute_script("localStorage.removeItem('wms-theme')")
    page.current_window.resize_to(1500, 1080)
  end

  teardown { page.current_window.resize_to(1400, 1400) }

  def screen(key)
    visit "/ui/system/#{key}"
    assert_selector "h1", text: Wms::SystemAdmin::PAGES.fetch(key)
    assert_selector ".ag-root"
  end

  def submit_editor
    within("dialog[open]") { click_button "저장" }
    assert_no_selector "dialog[open]"
    assert_text "저장했습니다."
  end

  def capture_screen(name)
    return unless ENV["SYS_SCREENSHOTS"] == "1"

    dir = Rails.root.join("tmp/sys-console")
    FileUtils.mkdir_p(dir)
    page.execute_script("window.scrollTo(0,0)")
    page.evaluate_async_script("const done=arguments[0]; document.fonts.ready.then(()=>setTimeout(()=>done(true),250))")
    page.driver.browser.save_screenshot(dir.join("#{name}.png").to_s)
  end

  test "SYS-13 edit, filter, transfer in both directions and check final access" do
    screen "departments"
    click_button "부서 등록"
    fill_in "부서 코드", with: "WH"
    fill_in "부서명", with: "물류운영팀"
    submit_editor
    assert_selector ".ag-row", text: "물류운영팀"
    screen "users"
    click_button "사용자 등록"
    fill_in "개발 로그인 ID", with: "test-pick"
    fill_in "표시명", with: "피킹 담당자"
    select "물류운영팀", from: "부서"
    capture_screen "user-form"
    submit_editor
    assert_selector ".ag-row", text: "피킹 담당자"
    find('input[aria-label="사용자 목록 검색"]').set("test-pick")
    assert_selector ".ag-row", count: 1
    within(".ag-row", text: "test-pick") { click_button "수정" }
    assert_field "표시명", with: "피킹 담당자"
    fill_in "표시명", with: "출고 담당자"
    submit_editor
    assert_selector ".ag-row", text: "출고 담당자"
    capture_screen "users"
    screen "groups"
    click_button "그룹 등록"
    fill_in "그룹명", with: "출고팀"
    submit_editor
    screen "permissions"
    %w[출고 재고·가용량].each { |name| find("#available .ag-cell[col-id=label]", text: name, exact_text: true).click }
    assert_text "선택 2건"
    accept_confirm { find('button[aria-label="메뉴 할당"]').click }
    assert_selector "#assigned .ag-row", text: "재고·가용량"
    find('input[value="PICKER"]').check
    find('input[value="VIEWER"]').check
    accept_confirm { click_button "역할 저장" }
    assert_selector "input[value=PICKER]:checked"
    assert_selector "#assigned .ag-row", text: "출고"
    capture_screen "permissions"
    screen "members"
    find("#available .ag-cell", text: "test-pick").click
    accept_confirm { find('button[aria-label="사용자 할당"]').click }
    assert_selector "#assigned .ag-row", text: "test-pick"
    capture_screen "members"
    screen "effective"
    within(".ag-row", text: "test-pick") { click_link "권한 조회" }
    assert_text "피킹 담당 (PICKER)"
    assert_selector ".ag-row", text: "출고팀"
    capture_screen "effective"
    screen "members"
    find("#assigned .ag-cell", text: "test-pick").click
    accept_confirm { find('button[aria-label="사용자 해제"]').click }
    assert_selector "#available .ag-row", text: "test-pick"
    screen "permissions"
    find("#assigned .ag-cell", text: "재고·가용량").click
    accept_confirm { find('button[aria-label="메뉴 해제"]').click }
    assert_selector "#available .ag-row", text: "재고·가용량"
    assert_selector "input[value=PICKER]:checked"
  end

  test "UI-DESIGN-14 state tabs and the magnifier button filter the list" do
    screen "departments"
    click_button "부서 등록"
    fill_in "부서 코드", with: "WH"
    fill_in "부서명", with: "물류운영팀"
    submit_editor
    click_button "부서 등록"
    fill_in "부서 코드", with: "OLD"
    fill_in "부서명", with: "폐지팀"
    select "중지", from: "상태"
    submit_editor
    assert_selector ".ag-row", count: 2
    assert_no_button "초기화"
    within('[role=group][aria-label="부서 목록 상태"]') { click_button "중지" }
    assert_selector ".ag-row", count: 1
    assert_selector ".ag-row", text: "폐지팀"
    assert_selector 'button[aria-pressed="true"]', text: "중지"
    within('[role=group][aria-label="부서 목록 상태"]') { click_button "전체" }
    assert_selector ".ag-row", count: 2
    find('input[aria-label="부서 목록 검색"]').set("WH")
    find('button[aria-label="부서 목록 조회"]').click
    assert_selector ".ag-row", count: 1
    assert_selector ".ag-row", text: "물류운영팀"
    click_button "초기화"
    assert_selector ".ag-row", count: 2
    find('input[aria-label="부서 목록 검색"]').send_keys("OLD", :enter)
    assert_selector ".ag-row", count: 1
    capture_screen "search-departments"
    click_button "초기화"
    screen "groups"
    click_button "그룹 등록"
    fill_in "그룹명", with: "출고팀"
    submit_editor
    [390, 1400].each do |width|
      page.current_window.resize_to(width, 900)
      %w[departments permissions members scopes].each do |key|
        visit "/ui/system/#{key}"
        assert_selector "h1", text: Wms::SystemAdmin::PAGES.fetch(key)
        assert_selector "[role=search]"
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{key} at #{width}"
        capture_screen "search-#{key}-#{width}"
      end
    end
    find('form[role=search] button[aria-label="조회"]').click
    assert_current_path(/user_id=/)
  end

  test "SYS-14 edit menu and program, choose code master, publish notice and view logs" do
    screen "menus"
    within(".ag-row", text: "/ui/stock") { click_button "수정" }
    fill_in "메뉴명", with: "센터 재고"
    submit_editor
    assert_link "센터 재고"
    capture_screen "menus"
    screen "programs"
    within(".ag-row", text: "/ui/stock") { click_button "수정" }
    fill_in "비고", with: "재고 조회용"
    submit_editor
    assert_selector ".ag-row", text: "재고 조회용"
    screen "codes"
    click_button "그룹 등록"
    fill_in "분류", with: "UNIT"
    fill_in "명칭", with: "단위"
    submit_editor
    click_button "코드 등록"
    fill_in "상세코드", with: "EA"
    fill_in "명칭", with: "개"
    submit_editor
    assert_selector ".ag-row", text: "EA"
    capture_screen "codes"
    screen "notices"
    click_button "공지 등록"
    fill_in "제목", with: "출고 마감 안내"
    fill_in "내용", with: "오늘의 출고 마감은 17시입니다."
    select "게시", from: "상태"
    submit_editor
    visit "/ui"
    find("summary", text: "출고 마감 안내").click
    assert_text "오늘의 출고 마감은 17시입니다."
    screen "logins"
    assert_selector ".ag-row", text: "로그인 성공"
    screen "visits"
    assert_selector ".ag-row", text: "공지사항관리"
    capture_screen "visits"
  end
end
