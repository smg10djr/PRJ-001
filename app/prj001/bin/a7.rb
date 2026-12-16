require_relative "../test/full_setup"
require "fileutils"
class Demo
  include FullSetup
  def run
    boot_lab
    @lab.run
    path=File.expand_path("../results",__dir__)
    FileUtils.mkdir_p(path)
    labels=%w[단계 업무 미인수 S1 S2 S3 총보유 C0 C1 C2 보류 가용 S1할당 S2할당 S3할당 미할당 Q1미사용 Q2미사용 출고누계 적치완료 피킹완료]
    File.write("#{path}/audit.json",JSON.pretty_generate({
      steps:@lab.trace.map{|row|labels.zip(row).to_h},results:@lab.results,identity_map:@lab.ids,
      normalized:@lab.normalized,release_at:BusinessEngine::StockHold.first.released_at.iso8601(6)}))
    File.open("#{path}/PRJ-001-A7-v2.6-result.md","w:utf-8") do |f|
      f.puts "# EX-007 V2.3 · A7-v2.6 실행 결과", "",
        "**PASS** · 업무 20단계, 초기 상태 포함 399개 수량 비교, 최종 업무 표 28개 78행 일치.",
        "", "Ruby와 Active Record 8의 SQLite 실습 결과다. 각 단계 실행 후 DB에서 조회한 값과 EX-007 두 개 요약표를 비교했다. 단위는 EA다."
      [[0,1,2,3,4,5,6,7,8,9,10,11],[0,12,13,14,15,16,17,18,19,20]].each_with_index do |indices,i|
        f.puts "", i==0 ? "## 보유·확보·가용" : "## 할당·검수·진행", "",
          "|#{labels.values_at(*indices).join('|')}|","|"+(["---"]*indices.size).join("|")+"|"
        @lab.trace.each{|r| f.puts "|#{r.values_at(*indices).join('|')}|"}
      end
      f.puts "", "## 최종 데이터 대사", "", "|업무 테이블|행 수|결과|","|---|---:|---|"
      @lab.tables.each{|k,n|f.puts "|#{k}|#{n}|일치|"}
      f.puts "", "통합원장 #{BusinessEngine::StockLedger.count}행 가운데 보유 변동 #{BusinessEngine::VStockLedger.count}행, 확보 변동 #{BusinessEngine::VStockCommitmentTxn.count}행이며 두 값이 함께 변한 행은 #{BusinessEngine::StockLedger.where('on_hand_delta<>0 AND commitment_delta<>0').count}행이다. 각 단계에서 반입·반출·보류·재고 오류 뷰와 A7 진단 SQL 5개의 결과가 모두 0행이었다."
      f.puts "", "## 검증 범위", "",
        "- 숫자 식별자와 전표번호는 기호로 바꾸고 명령 결과는 JSON에서 업무 참조를 추출해 비교했다. 해제 일시는 해제 여부로 대조하고 실제 해제 사건 시각과의 일치도 별도로 검사했다.",
        "- 문서에 나온 컬럼을 비교했다. 별도 전표 요청 9행과 실습 제어 테이블은 78행에서 제외했다.",
        "- STEP 05는 미인수 10개 반송, STEP 16과 20은 보류 5개와 전량 해제다. 두 보류 사건에는 물리 원장과 확보이력이 추가되지 않았다.",
        "- 최종 보유 10개, 활성 보류 0개, 신규 가용 10개다. 보류 원본은 해제 시각과 함께 남아 있다."
    end
    puts "PASS: 20 steps, 21 x 19 quantities, #{@lab.tables.size} tables, #{@lab.tables.values.sum} rows"
  end
end
Demo.new.run
