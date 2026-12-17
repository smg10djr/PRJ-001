"""PRJ-001 재고 엔진 내부 구조도 생성기 (Excalidraw + SVG).

  python3 tools/engine_diagrams.py

docs/25-model/engine-structure/ 아래에 그림 세 장을 만든다.
  - *.excalidraw : excalidraw.com 또는 Obsidian Excalidraw 플러그인에서 열어 고칠 수 있는 원본
  - *.svg        : GitHub·Obsidian에서 바로 보이는 그림 (같은 좌표로 이 스크립트가 직접 그림)

그림 내용은 app/prj001(엔진)과 app/wms(Rails) 소스를 읽고 손으로 적은 설명이다.
소스가 바뀌면 이 파일의 문구를 고치고 다시 실행한다. 업무 소스와 DDL은 읽지도 쓰지도 않는다.
"""
from pathlib import Path
from xml.sax.saxutils import escape
import hashlib
import json
import math

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs/25-model/engine-structure"
FONT = "'Noto Sans KR','Malgun Gothic','Apple SD Gothic Neo',sans-serif"

# 색: 단계별 의미를 고정한다.
C = {
    "rails": ("#e7f5ff", "#1971c2"),   # Rails 앱
    "prep": ("#f8f9fa", "#495057"),    # 트랜잭션 밖 준비 단계
    "tx": ("#ebfbee", "#2f9e44"),      # 트랜잭션 안 단계
    "core": ("#fff9db", "#e67700"),    # 원장·잔액 갱신
    "check": ("#f3f0ff", "#6741d9"),   # 검산
    "fail": ("#fff5f5", "#c92a2a"),    # 실패·롤백
    "note": ("#fffbe6", "#b08800"),    # 통장 비유 메모
    "ext": ("#f1f3f5", "#868e96"),     # 엔진 밖 참고 테이블
    "lab": ("#fff0f6", "#a61e4d"),     # 실험(labs)
}


def text_width(s, size):
    w = 0.0
    for ch in s:
        if ord(ch) >= 0x1100:
            w += size * 0.96
        elif ch == " ":
            w += size * 0.28
        elif ch in "ilI.,:;|'!()[]":
            w += size * 0.3
        elif ch.isupper() or ch in "_MW—→":
            w += size * 0.66
        else:
            w += size * 0.56
    return w


class Diagram:
    def __init__(self, name, title):
        self.name = name
        self.title = title
        self.elements = []
        self.boxes = {}
        self.svg = []
        self.n = 0
        self.maxx = 0
        self.maxy = 0

    # ---------- ids ----------
    def _id(self, hint):
        self.n += 1
        return f"{self.name}-{hint}-{self.n}"

    def _seed(self, eid):
        return int(hashlib.sha256(eid.encode()).hexdigest()[:8], 16)

    def _base(self, eid, kind, x, y, w, h, stroke, fill, **extra):
        el = {
            "id": eid, "type": kind, "x": round(x, 2), "y": round(y, 2),
            "width": round(w, 2), "height": round(h, 2), "angle": 0,
            "strokeColor": stroke, "backgroundColor": fill, "fillStyle": "solid",
            "strokeWidth": 2, "strokeStyle": "solid", "roughness": 0, "opacity": 100,
            "groupIds": [], "frameId": None, "roundness": None,
            "seed": self._seed(eid), "version": 1, "versionNonce": self._seed(eid + "n"),
            "isDeleted": False, "boundElements": [], "updated": 1, "link": None, "locked": False,
        }
        el.update(extra)
        self.elements.append(el)
        if kind != "arrow":
            self.maxx = max(self.maxx, x + w)
            self.maxy = max(self.maxy, y + h)
        else:
            self._mx, self._my = self.maxx, self.maxy
        return el

    # ---------- primitives ----------
    def text(self, x, y, s, size=16, color="#1e1e1e", bold=False, align="left", group=None, width=None):
        lines = s.split("\n")
        lh = size * 1.25
        w = width or max(text_width(line, size) for line in lines)
        h = lh * len(lines)
        eid = self._id("t")
        tx = x if align == "left" else x - w / 2
        self._base(eid, "text", tx, y, w, h, color, "transparent",
                   fontSize=size, fontFamily=2, text=s, originalText=s,
                   textAlign=align, verticalAlign="top", containerId=None,
                   autoResize=True, lineHeight=1.25, groupIds=[group] if group else [])
        anchor = "start" if align == "left" else "middle"
        weight = "700" if bold else "400"
        out = [f'<text x="{x:.1f}" y="{y + size:.1f}" font-size="{size}" font-weight="{weight}" '
               f'fill="{color}" text-anchor="{anchor}">']
        for i, line in enumerate(lines):
            dy = 0 if i == 0 else lh
            out.append(f'<tspan x="{x:.1f}" dy="{dy:.1f}">{escape(line)}</tspan>')
        out.append("</text>")
        self.svg.append("".join(out))
        return h

    def rect(self, x, y, w, h, style, dashed=False, group=None, key=None, radius=True, sw=2):
        fill, stroke = C[style]
        eid = self._id(key or "r")
        el = self._base(eid, "rectangle", x, y, w, h, stroke, fill,
                        roundness={"type": 3} if radius else None,
                        strokeStyle="dashed" if dashed else "solid", strokeWidth=sw,
                        groupIds=[group] if group else [])
        dash = ' stroke-dasharray="10 7"' if dashed else ""
        rx = 12 if radius else 0
        self.svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" '
                        f'stroke="{stroke}" stroke-width="{sw}"{dash}/>')
        if key:
            self.boxes[key] = (x, y, w, h, el)
        return el

    def card(self, key, x, y, w, title, lines=(), style="tx", reject=None, sub=None, size=15):
        """제목 + 본문 + (선택) 거절 사유가 있는 상자. 높이는 내용으로 정한다."""
        group = self._id("g")
        lh = size * 1.25
        h = 14 + 24 + (20 if sub else 0) + lh * len(lines) + (lh + 6 if reject else 0) + 12
        self.rect(x, y, w, h, style, group=group, key=key)
        stroke = C[style][1]
        cy = y + 12
        self.text(x + 16, cy, title, 19, stroke, bold=True, group=group)
        cy += 28
        if sub:
            self.text(x + 16, cy - 2, sub, 14, "#868e96", group=group)
            cy += 20
        for line in lines:
            if text_width(line, size) > w - 24:
                print(f"  WARN overflow in {key} ({text_width(line, size):.0f} > {w - 24}): {line}")
            self.text(x + 16, cy, line, size, "#1e1e1e", group=group)
            cy += lh
        if reject:
            if text_width("거절: " + reject, size - 1) > w - 24:
                print(f"  WARN overflow in {key} reject")
            self.text(x + 16, cy + 4, "거절: " + reject, size - 1, C["fail"][1], group=group)
        return h

    def note(self, x, y, w, s, size=14, style="note"):
        lines = wrap(s, w - 28, size)
        h = 16 + size * 1.25 * len(lines) + 10
        self.rect(x, y, w, h, style, radius=False, sw=1)
        self.text(x + 14, y + 10, "\n".join(lines), size, "#5c4a00" if style == "note" else C[style][1])
        return h

    def arrow(self, a, b, sa="b", sb="t", label=None, dashed=False, color="#495057",
              via=None, label_at=None, size=14, both=False):
        p0 = self._port(a, sa)
        p1 = self._port(b, sb)
        pts = [p0] + list(via or []) + [p1]
        eid = self._id("a")
        xs = [p[0] for p in pts]
        ys = [p[1] for p in pts]
        el = self._base(eid, "arrow", p0[0], p0[1], max(xs) - min(xs), max(ys) - min(ys),
                        color, "transparent",
                        strokeStyle="dashed" if dashed else "solid",
                        roundness={"type": 2} if not via else None,
                        points=[[round(px - p0[0], 2), round(py - p0[1], 2)] for px, py in pts],
                        lastCommittedPoint=None,
                        startBinding={"elementId": self.boxes[a][4]["id"], "focus": 0, "gap": 4},
                        endBinding={"elementId": self.boxes[b][4]["id"], "focus": 0, "gap": 4},
                        startArrowhead="arrow" if both else None, endArrowhead="arrow",
                        elbowed=False)
        self.maxx = max([self._mx] + xs)
        self.maxy = max([self._my] + ys)
        for k in (a, b):
            self.boxes[k][4]["boundElements"].append({"id": eid, "type": "arrow"})
        dash = ' stroke-dasharray="8 6"' if dashed else ""
        mk = f'marker-end="url(#ah-{color[1:]})"'
        if both:
            mk += f' marker-start="url(#ah-{color[1:]})"'
        path = " ".join(f"{px:.1f},{py:.1f}" for px, py in pts)
        self.svg.append(f'<polyline points="{path}" fill="none" stroke="{color}" stroke-width="2"{dash} {mk}/>')
        self._markers.add(color)
        if label:
            if label_at:
                lx, ly = label_at
            else:
                mid = len(pts) // 2
                (x0, y0), (x1, y1) = pts[mid - 1], pts[mid]
                lx, ly = (x0 + x1) / 2 + 8, (y0 + y1) / 2 - 10
            lines = label.split("\n")
            w = max(text_width(s, size) for s in lines) + 12
            h = size * 1.25 * len(lines) + 6
            self.svg.append(f'<rect x="{lx - 6:.1f}" y="{ly - 3:.1f}" width="{w:.1f}" height="{h:.1f}" '
                            f'rx="4" fill="#ffffff" fill-opacity="0.92"/>')
            self.text(lx, ly, label, size, color)

    _markers = set()

    def _port(self, key, side):
        x, y, w, h, _ = self.boxes[key]
        frac = 0.5
        if len(side) > 1:
            side, frac = side[0], float(side[1:])
        return {
            "t": (x + w * frac, y), "b": (x + w * frac, y + h),
            "l": (x, y + h * frac), "r": (x + w, y + h * frac),
        }[side]

    # ---------- output ----------
    def save(self):
        OUT.mkdir(parents=True, exist_ok=True)
        doc = {
            "type": "excalidraw", "version": 2, "source": "PRJ-001 tools/engine_diagrams.py",
            "elements": self.elements,
            "appState": {"viewBackgroundColor": "#ffffff", "gridSize": None},
            "files": {},
        }
        (OUT / f"{self.name}.excalidraw").write_text(
            json.dumps(doc, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
        W, H = math.ceil(self.maxx + 50), math.ceil(self.maxy + 50)
        defs = "".join(
            f'<marker id="ah-{c[1:]}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="8" '
            f'markerHeight="8" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{c}"/></marker>'
            for c in sorted(self._markers))
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" '
               f'font-family="{FONT}">\n<defs>{defs}</defs>\n'
               f'<rect width="{W}" height="{H}" fill="#ffffff"/>\n' + "\n".join(self.svg) + "\n</svg>\n")
        (OUT / f"{self.name}.svg").write_text(svg, encoding="utf-8")
        print(f"wrote {self.name}: {len(self.elements)} elements, {W}x{H}")


def wrap(s, width, size):
    out = []
    for para in s.split("\n"):
        line = ""
        for word in para.split(" "):
            cand = (line + " " + word).strip()
            if text_width(cand, size) <= width or not line:
                line = cand
            else:
                out.append(line)
                line = word
        out.append(line)
    return out


# =====================================================================
# 1. 명령 처리 흐름
# =====================================================================
def flow():
    d = Diagram("01-command-flow", "명령 처리 흐름")
    d.text(60, 30, "재고 엔진 명령 처리 흐름 (app/prj001, A7 V2.6 · SQLite · AUTH-04 권한 연결)", 28, "#1e1e1e", bold=True)
    d.text(60, 74, "반입확정 한 건이 Rails API에서 들어와 원장과 잔액에 반영될 때까지(2026-12-17 기준). 노란 메모는 은행 통장 비유, 오른쪽 열은 정책 훅·감사 행.", 16, "#495057")

    X, W, NX, NW, GAP = 80, 860, 980, 400, 22
    y = 120

    def step(key, title, lines, style, reject=None, memo=None, sub=None):
        nonlocal y
        h = d.card(key, X, y, W, title, lines, style, reject, sub)
        if memo:
            nh = d.note(NX, y, NW, memo)
            h = max(h, nh)
        y += h + GAP
        return h

    # Rails 구역
    top = y
    y += 44
    step("s0", "① 입구 — Rails API (app/wms)", [
        "POST /api/v1/receipts → ReceiptsController: 1MB 제한, 모르는 필드 거절",
        "  (actor_id · approval · role 같은 신분 필드는 400 UNKNOWN_PARAM)",
        "인증 WMS_AUTH_MODE — legacy: 공용 토큰 · user: Bearer → 검증기 → ACTIVE wms_user",
        "  user 모드에서는 공용 토큰으로 넘어가는 길이 없다 (검증기가 없으면 503)",
        "Wms::EngineGateway: authorize·approval·evidence·business_day를 서버가 만든다 (E1)",
        "  user 모드는 시도마다 새 Wms::ExecutionPolicy(principal, action) — Proc 금지 (E6)",
        "엔진은 트랜잭션으로 감싸지 않고 부른다 (E2) · BUSY만 같은 입력으로 최대 3번 (E4)",
        "엔진 오류 뒤 record_denied!: 새 트랜잭션에서 DENIED 감사 1행 (BUSY는 제외)",
    ], "rails", "UNAUTHORIZED · FORBIDDEN · AUTH_NOT_CONFIGURED · PAYLOAD_TOO_LARGE · UNKNOWN_PARAM",
        "창구 직원이 손님 신분증을 발급처에서 확인하고, 직원 명부(wms_user)에 있는 재직자인지 본다. 손님이 적어 온 날짜·권한은 믿지 않는다.")
    rails_h = y - top - GAP + 18
    zone_rails = (X - 30, top, W + NW + 160, rails_h)

    # 준비 구역
    top2 = y
    y += 44
    step("s1", "② 창구 배정 — BusinessEngine::Executor.call", [
        "lines 배열이 있는 RECEIPT_CONFIRM → ReceiptDocument (다건 반입)",
        "문서 등록 명령 → Documents · 확보 해제·취소·부족·반품 8종 → OutboundChanges",
        "SHORTAGE_COUNT → CountResolution · 그 밖의 재고 명령 → Executor",
        "authorize 는 ExecutionPolicy.wrap 으로 정책 객체가 된다 (D9)",
        "  Proc → Legacy(추가 검사·감사 없음) · 객체는 훅 5개 필수 · 그 밖은 POLICY 거절",
    ], "prep", "POLICY", "입금·출금·예약처럼 업무마다 담당 창구가 정해져 있다.")
    step("s2", "③ 시나리오 확인 — Plan.load", [
        "config/scenarios/<코드>.yml 을 읽어 approved.json 의 SHA-256 과 비교한다",
        "FLOWS: 입력 필드와 Action 순서 고정 · ACTIONS: 단계마다 입력·출력 형식 검사",
    ], "prep", "UNKNOWN_CODE · UNAPPROVED · PLAN · ORDER · PORTS · TYPE",
        "승인 도장이 찍힌 업무 양식만 받는다. 양식을 몰래 고치면 도장(해시)이 맞지 않아 접수가 막힌다.")
    step("s3", "④ 입력 검증", [
        "필드 이름·개수 정확히 일치 · request_key·source_id 형식 · ID는 양의 정수",
        "수량은 정수 12자리·소수 3자리, BigDecimal로 읽는다 (ADR-DEV-005) · 날짜 YYYY-MM-DD",
    ], "prep", "FIELDS · KEY · ID · PRECISION · QTY · DATE",
        "전표 빈칸과 금액 자릿수를 먼저 본다.")
    step("s4", "⑤ 실행 조건·권한", [
        "바깥 트랜잭션이 열려 있으면 거절 · 프로토타입은 SQLite에서만 실행",
        "scope(창고·화주·품목)를 DB에서 찾아 정책의 call(code, scope)로 사전 확인",
        "  user 모드: 코드와 action 일치 · 사용자 ACTIVE · 그 쌍에 미회수 부여가 있는지",
        "  (트랜잭션 밖의 가벼운 확인일 뿐, 결정은 ⑥ begin_attempt! 에서 다시 한다)",
    ], "prep", "OUTER_TRANSACTION · UNSUPPORTED_LAB_DATABASE · DENIED",
        "이 계좌를 만질 권한이 있는 직원인지 먼저 눈으로 확인한다. 정식 확인은 창구 안에서 다시 한다.")
    prep_h = y - top2 - GAP + 18
    zone_prep = (X - 30, top2, W + NW + 160, prep_h)

    # 트랜잭션 구역
    top3 = y
    y += 44
    step("s5", "⑥ 시도 시작 · 중복 방지 — begin_attempt! · COMMAND_RECEIPT", [
        "begin_attempt!: 사용자·부여를 캐시 없이 다시 읽고, (창고·화주) 쌍마다 부여 1건을 고정",
        "  (새 attempt_id 발급 · 부여가 없거나 회수됐으면 DENIED)",
        "(source_system, request_key)로 찾는다 — 전표 등록 명령은 BE_DOC_REQUEST·request_id",
        "있으면: authorize_replay!(최초 실행자만) → 내용 해시 비교 → 저장 결과 반환 → record_replay!",
        "  (해시 비교보다 권한 확인이 먼저라 타인에게는 비교 결과가 보이지 않는다)",
        "없으면: 접수 행을 만들고 command_id 를 발급",
    ], "tx", "REQUEST_CONFLICT · INCOMPLETE · DENIED",
        "번호표. 같은 번호표를 두 번 내면 거래를 또 하지 않고 영수증만 다시 준다. 단, 처음 낸 직원 본인에게만.")
    step("s6", "⑦ 영업일 확인 — BE_PERIOD", [
        "effective_date 가 서버 영업일과 같은지 보고, 그 영업일 행을 잠가 OPEN 인지 확인",
    ], "tx", "PERIOD_MISMATCH · PERIOD_MISSING · CLOSED",
        "마감한 날짜의 통장에는 쓰지 않는다.")
    step("s7", "⑧ 정해진 순서로 잠금", [
        "STOCK_AVAIL_CTRL(창고·화주·품목) → 업무 원천 행 (도착행·검수 / 작업·작업행 / 출고행·확보)",
        "→ STOCK_SLICE 여러 개는 slice_id 오름차순 → scope 다시 확인",
        "→ 같은 source_key 의 WORK_EVENT 가 이미 있으면 사건 중복",
    ], "tx", "STALE_SCOPE · DUPLICATE_EVENT · EVENT_CONFLICT",
        "관련 통장을 늘 같은 순서로 잠근다. 두 창구가 서로 상대 통장을 기다리며 멈추는 일(교착)을 막는다.")
    step("s8", "⑨ 단계 실행 — YAML steps 순서대로", [
        "CHECK_*: 업무 규칙 (검수 합격량, 화물 보관량, 가용량, 작업 한도 … Rules)",
        "CREATE_EVENT: WORK_EVENT 1행 (사건 = 거래 한 건)",
        "업무 전표: RECEIPT·RECEIPT_LINE·CUSTODY_MOVEMENT, 작업 진척, 출하 등",
        "증빙 명령(SHORTAGE_COUNT · CHECK_DISPOSE:MISSING)은 저장 증빙을 DB에서 다시 읽어 대조",
        "  approval = verify_approval!: 승인자 부여·역할·상태 재확인, 승인자≠실행자≠등록자",
        "  consume!: 상태·승인자·approved_grant_id·원장 위치가 모두 맞을 때만 UPDATE 1행",
    ], "tx", "PASS_LIMIT · CUSTODY · AVAILABLE · TASK_LIMIT · ORDER_LIMIT · EVIDENCE_* · MANAGER_REQUIRED …",
        "거래 내용을 심사한 다음 거래 번호를 붙인다.")
    step("s9", "⑩ 원장 기록 · 잔액 갱신", [
        "STOCK_LEDGER 에 leg 기록: on_hand_delta(보유 증감) · commitment_delta(확보 증감)",
        "STOCK_SLICE 보유·할당 갱신 — 읽어 둔 잔액이 그대로일 때만 UPDATE",
        "STOCK_COMMITMENT.open_qty · STOCK_AVAIL_CTRL.unalloc_reserved_qty 갱신",
    ], "core", "STALE_BALANCE · INVALID_LEG · MOVEMENT_ONLY",
        "거래내역에 한 줄 쓰고, 같은 순간에 잔액 칸도 고친다. 둘 중 하나만 바뀌는 일은 없다.")
    step("s10", "⑪ 커밋 전 검산 — verify", [
        "이번 사건의 leg 가 계획한 leg 와 같은지",
        "구획 보유량 = 원장 on_hand_delta 합 · 구획 할당량 = 확보 open_qty 합",
        "미할당 예약 합계와 가용량 변화가 예상과 같은지",
    ], "check", "LEGS · BALANCE · ALLOCATED · CTRL · RIGHTS · AVAILABILITY_DRIFT",
        "잔액이 거래내역 합과 맞는지 그 자리에서 대조한다. 안 맞으면 거래 자체를 취소한다.")
    step("s11", "⑫ 결과 저장 · 성공 감사 · COMMIT", [
        "COMMAND_RECEIPT.result_data 에 결과 JSON 저장",
        "record_success!: AUTH_AUDIT 에 COMMAND_COMMITTED 1행 (행위자 · 사용한 부여 · 명령 또는 전표 번호)",
        "  감사 기록이 실패하면 예외 → 업무 변경도 전부 롤백 (결과만 있고 근거가 없는 상태 금지)",
        "→ COMMIT → Rails가 JSON 응답",
    ], "tx", None, "영수증을 번호표에 붙이고, 누가 어떤 권한으로 처리했는지 같은 장부에 도장을 찍는다.")
    tx_h = y - top3 - GAP + 18
    zone_tx = (X - 30, top3, W + NW + 160, tx_h)

    # 오른쪽 바깥: 재처리와 실패
    FX = X + W + NW + 170
    RW = 640
    d.card("hooks", FX, d.boxes["s1"][1], RW, "정책 객체의 훅 5개 (D9)", [
        "call(code, scope) — 트랜잭션 밖 사전 확인 (true/false)",
        "begin_attempt!(code, resource, scopes) — 시도 시작, 부여 고정",
        "authorize_replay!(resource, row, scopes) — 재현 허용 확인",
        "record_replay!(resource, row) — 재현 감사 1행",
        "record_success!(resource, row, scopes) — 성공 감사 1행",
        "approval: verify_approval! — 증빙 명령의 승인자 재확인",
        "resource: :command(COMMAND_RECEIPT) · :document(BE_DOC_REQUEST)",
        "엔진은 역할 이름도 인증기관도 모른다. 거절 사유는 정책 안에 두고",
        "밖으로는 DENIED 하나만 낸다.",
    ], "prep")
    d.card("replay", FX, d.boxes["s5"][1], RW, "같은 번호표가 다시 오면", [
        "처음 낸 직원 본인이고 내용이 같으면 저장된 결과를 반환 (REPLAY_ALLOWED)",
        "재고·원장은 다시 바꾸지 않는다",
        "타인(NOT_OWNER) · 과거 legacy 결과(NOT_ORIGIN) · 범위 변경(SCOPE_CHANGED)은",
        "  모두 바깥에는 DENIED 403 — 내용이 다른지도 알려 주지 않는다",
        "동시에 두 번 오면 한쪽은 UNIQUE 충돌 → 롤백이 끝난 뒤",
        "  새 트랜잭션에서 begin_attempt! → authorize_replay! → 재현",
    ], "tx")
    d.card("fail", FX, d.boxes["s9"][1], RW, "실패하면 전부 취소", [
        "어느 단계든 Error → ROLLBACK",
        "접수 행·사건·원장·잔액·성공 감사 행이 모두 사라진다",
        "거절 감사(DENIED)는 롤백 뒤 별도 트랜잭션에 남는다",
        "  (기록이 실패해도 응답은 원래 오류, 서버 로그에 경보)",
        "Api::BaseController → Wms::ErrorMapper",
        "400 입력 · 401 인증 · 403 권한·미매핑 · 404 없음",
        "409 중복·충돌 · 422 업무 규칙",
        "500 엔진 검산(ENGINE_INVARIANT) · 503 BUSY·인증 미설정",
    ], "fail")
    d.card("audit", FX, d.boxes["s9"][1] + d.boxes["fail"][3] + 40, RW, "AUTH_AUDIT 에 남는 행 13종 (D6·D7)", [
        "COMMAND_COMMITTED · REPLAY_ALLOWED — 엔진 트랜잭션 안",
        "APPROVER_RECHECK — 증빙을 소비하는 명령 안",
        "REGISTERED · APPROVAL_COMMITTED · CANCELLED — 증빙 서비스",
        "GRANTED · REVOKED · USER_CREATED · USER_DISABLED",
        "  · USER_ENABLED · BOOTSTRAP — 사용자 관리·최초 관리자",
        "DENIED — 거절 (별도 기록)",
        "INSERT 만 허용 · REPLACE·DELETE 금지 · 트리거 없음",
        "  변조는 v_auth_errors 뷰로 찾는다 (D10)",
    ], "core")

    # 커밋 후 점검
    y += 30
    d.card("after", X, y, W, "커밋 뒤 점검 (엔진 호출 밖)", [
        "v_invariant_errors 뷰: R1 원장 · R2 할당 · R3 확보 이력 · R4 미할당 · R5 주문 한도 · R6 보류 · R7 단계",
        "v_auth_errors 뷰(8검사): 중지 사용자의 열린 부여 · 부여/회수/승인 감사 누락 · 승인 근거 불일치",
        "  · 결과 없는 성공 감사 · 활성 상태의 부트스트랩 계정",
        "bin/check.rb: 엔진 시험 전체 + EX-007 각 단계 뒤 불변식 + auth 묶음(EB01~09) + Rails 시험(AT01~21)",
        "  (SQLite, CI에서도 실행. PostgreSQL 잠금·동시성과 AT16(AI)·AT18은 미검증)",
    ], "check")
    d.note(NX, y, NW, "월말에 통장을 정리하듯, 거래가 다 끝난 뒤 장부 전체를 다시 맞춰 본다.")
    y2 = y + 190
    d.card("daily", X, y2, W, "일별 대사 — 실험 단계 (app/labs/p03_04)", [
        "마감 잔액 + 그날 원장 증감 = 현재 잔액 인지 lab_ 테이블에서 대조, 차이는 불일치로 등록",
        "업무 테이블은 바꾸지 않음 · 영구 대사 테이블은 아직 승인 전",
    ], "lab")

    # 구역 배경 (맨 뒤에 깔리도록 앞쪽에 넣는다)
    zones = [(zone_rails, "rails", "Rails 앱 — app/wms"),
             (zone_prep, "prep", "엔진 · 트랜잭션 밖 준비 (실패해도 DB에 아무것도 남지 않음)"),
             (zone_tx, "tx", "하나의 DB 트랜잭션 — ⑥~⑫(업무 변경과 성공·재현 감사 행)는 전부 반영되거나 전부 취소된다")]
    zone_svg = []
    zone_el = []
    for (zx, zy, zw, zh), st, label in zones:
        before = len(d.elements), len(d.svg)
        d.rect(zx, zy, zw, zh, st, dashed=True, sw=2)
        d.text(zx + 20, zy + 12, label, 17, C[st][1], bold=True)
        zone_el += d.elements[before[0]:]
        zone_svg += d.svg[before[1]:]
        del d.elements[before[0]:]
        del d.svg[before[1]:]
    d.elements[:0] = zone_el
    d.svg[:0] = zone_svg

    # 흐름 화살표
    chain = ["s0", "s1", "s2", "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11"]
    for a, b in zip(chain, chain[1:]):
        d.arrow(a, b, "b0.55", "t0.55", color="#343a40")
    d.arrow("s11", "after", "b0.55", "t0.55", color="#343a40")
    # 재처리 분기와 실패 분기: 단계 사이 빈 줄을 따라 오른쪽으로 뺀다
    def side(src, dst, label, color, dashed):
        sx, sy, sw, sh, _ = d.boxes[src]
        gy = sy + sh + GAP / 2
        dy = d.boxes[dst][1] + 40
        d.arrow(src, dst, "b0.97", "l" + str(40 / d.boxes[dst][3]), label=label, color=color, dashed=dashed,
                via=[(sx + sw * 0.97, gy), (FX - 30, gy), (FX - 30, dy)], label_at=(X + W + 40, gy - 24))
    side("s5", "replay", "같은 번호표 → 저장 결과 재반환", "#2f9e44", False)
    side("s10", "fail", "검산 실패 → ROLLBACK", "#c92a2a", True)
    d.save()


# =====================================================================
# 2. 핵심 테이블 관계
# =====================================================================
def tables():
    d = Diagram("02-core-tables", "핵심 테이블 관계")
    d.text(60, 30, "재고 엔진 핵심 테이블 — 무엇이 무엇을 갱신하나", 28, "#1e1e1e", bold=True)
    d.text(60, 74, "app/prj001/db/01_schema.sql · 02_lab.sql 기준. 실선 화살표 = 외래키(N → 1), 점선 = 엔진이 검사하는 관계. 괄호 안은 통장 비유.", 16, "#495057")

    W = 430

    def tbl(key, x, y, name, alias, cols, style="tx", foot=None):
        return d.card(key, x, y, W, name, cols, style, None, sub=alias, size=14) if not foot else \
            d.card(key, x, y, W, name, cols + [foot], style, None, sub=alias, size=14)

    tbl("cmd", 60, 130, "COMMAND_RECEIPT", "번호표 · 영수증 보관함", [
        "PK command_id",
        "UK (source_system, request_key)",
        "payload_hash — 요청 내용 지문",
        "result_data — 처리 결과 JSON (재요청 때 그대로 반환)",
    ])
    tbl("evt", 620, 130, "WORK_EVENT", "거래 한 건", [
        "PK event_id · FK command_id",
        "UK source_key — 전역 사건키 (같은 거래 두 번 금지)",
        "event_type: RECEIPT · PUTAWAY · RESERVE · ALLOCATE",
        "  · PICK · SHIP · HOLD · RELEASE_HOLD …",
        "effective_date · hold_id · hold_qty_delta",
    ])
    tbl("per", 1180, 130, "BE_PERIOD", "영업일 달력 (실습 테이블)", [
        "PK business_day",
        "status: OPEN / CLOSED",
        "명령마다 해당 영업일 행을 잠그고 OPEN 확인",
    ], "ext")
    tbl("led", 620, 450, "STOCK_LEDGER", "통장 거래내역 — 한 줄 = leg", [
        "PK (event_id, leg_no) · FK event_id",
        "slice_id — 어느 구획의 보유가 바뀌었나",
        "commitment_id — 어느 확보가 바뀌었나",
        "on_hand_delta — 보유 증감 (+ 입고 / − 출고)",
        "commitment_delta — 확보 증감",
        "보류 사건은 원장 0행도 허용",
    ], "core")
    tbl("slc", 60, 800, "STOCK_SLICE", "계좌 잔액 — 구획별 현재량", [
        "PK slice_id",
        "UK (창고, 화주, 품목, 위치, LOT, 상태)",
        "on_hand_qty — 보유량 (통장 잔액)",
        "allocated_qty — 할당량 (출금 예정으로 묶인 돈)",
        "CHECK 0 ≤ 할당 ≤ 보유",
    ], "core")
    tbl("com", 1180, 800, "STOCK_COMMITMENT", "출금 예약", [
        "PK commitment_id · FK outbound_line_id",
        "commitment_stage:",
        "  UNALLOCATED (slice_id 없음, 품목 단위 예약)",
        "  ALLOCATED (보관 구획 지정) · PICKED (출하장)",
        "open_qty — 아직 나가지 않은 확보 수량",
    ], "core")
    tbl("hld", 60, 1150, "STOCK_HOLD", "지급 정지", [
        "PK hold_id · FK slice_id",
        "hold_qty · hold_reason (PICK_SHORTAGE면 실사 차단)",
        "released_at — NULL이면 보류 중",
    ], "fail")
    tbl("ctl", 620, 1150, "STOCK_AVAIL_CTRL", "예약 한도 장부 · 잠금 기준점", [
        "PK (창고, 화주, 품목)",
        "unalloc_reserved_qty — 구획 미지정 예약 합계",
        "모든 재고 명령이 이 행을 가장 먼저 잠근다",
    ], "core")
    tbl("obl", 1180, 1150, "OUTBOUND_LINE", "출고 요청 (엔진 밖 업무 문서)", [
        "PK outbound_line_id",
        "request_qty · issued_qty · cancelled_qty",
    ], "ext")

    blue = "#1971c2"
    d.arrow("evt", "cmd", "l0.4", "r0.4", label="명령 1 :\n사건 N", color=blue,
            label_at=(512, d.boxes["cmd"][1] + d.boxes["cmd"][3] * 0.4 + 10))
    d.arrow("led", "evt", "t", "b", label="사건 1 : leg N", color=blue)
    d.arrow("led", "slc", "l0.4", "t0.6", label="slice_id", color=blue,
            via=[(d.boxes["slc"][0] + W * 0.6, d.boxes["led"][1] + d.boxes["led"][3] * 0.4)],
            label_at=(330, d.boxes["led"][1] + d.boxes["led"][3] * 0.4 - 28))
    d.arrow("led", "com", "r0.4", "t0.4", label="commitment_id", color=blue,
            via=[(d.boxes["com"][0] + W * 0.4, d.boxes["led"][1] + d.boxes["led"][3] * 0.4)],
            label_at=(1100, d.boxes["led"][1] + d.boxes["led"][3] * 0.4 - 28))
    d.arrow("com", "slc", "l0.55", "r0.55", label="ALLOCATED·PICKED 만 구획 지정", color=blue)
    d.arrow("com", "obl", "b", "t", label="출고행 1 : 확보 N", color=blue)
    d.arrow("hld", "slc", "t", "b", label="구획에 걸린 보류", color=blue)
    d.arrow("evt", "hld", "l0.85", "t0.85", label="HOLD · RELEASE_HOLD 사건", color=blue,
            via=[(560, d.boxes["evt"][1] + d.boxes["evt"][3] * 0.85), (560, 1110),
                 (60 + W * 0.85, 1110)], label_at=(400, 1080))
    d.arrow("slc", "ctl", "r0.85", "t0.2", label="(창고·화주·품목)", color=blue,
            via=[(620 + W * 0.2, d.boxes["slc"][1] + d.boxes["slc"][3] * 0.85)],
            label_at=(500, d.boxes["slc"][1] + d.boxes["slc"][3] * 0.85 - 28))
    d.arrow("com", "ctl", "l0.9", "t0.8", color=blue,
            via=[(620 + W * 0.8, d.boxes["com"][1] + d.boxes["com"][3] * 0.9)])
    d.arrow("evt", "per", "r0.4", "l0.4", label="effective_date\n(FK 아님,\n엔진 검사)", color="#868e96", dashed=True,
            label_at=(1066, d.boxes["evt"][1] + d.boxes["evt"][3] * 0.4 + 10))

    # 오른쪽: 검산 규칙과 가용량
    RX = 1680
    d.card("inv", RX, 130, 560, "검산 규칙 — v_invariant_errors", [
        "R1  구획 보유량 = Σ 원장 on_hand_delta",
        "R2  구획 할당량 = Σ 그 구획 확보 open_qty",
        "R3  확보 open_qty = Σ 원장 commitment_delta",
        "R4  미할당 예약 합계 = Σ UNALLOCATED open_qty",
        "R5  확보 + 출고 + 취소 ≤ 요청 수량",
        "R6  할당 + 보류 ≤ 보유",
        "R7  ALLOCATED는 보관 구획, PICKED는 출하장 구획",
        "",
        "명령마다 커밋 전에 관련 행만 같은 식으로 검산하고,",
        "뷰는 전체를 다시 볼 때 쓴다.",
    ], "check")
    d.card("avail", RX, 560, 560, "가용량 — v_availability", [
        "가용량 = Σ (보유 − 할당 − 보류)  ← 보관 구획 · AVAILABLE ·",
        "                                     실사 차단 아닌 구획만",
        "          − 미할당 예약 합계 (STOCK_AVAIL_CTRL)",
        "",
        "도착·검수는 보유량을 늘리지 않는다.",
        "반입확정부터 보유량이 생기고, 적치 후에야 가용량이 된다.",
    ], "check")
    d.note(RX, 820, 560,
           "통장 비유: 보유량은 통장 잔액, 할당량은 특정 통장에서 빠질 돈, 미할당 예약은 "
           "'어느 통장이든 이만큼은 쓸 것'이라는 약속, 보류는 지급 정지. 가용량은 지금 새로 약속해 줄 수 있는 돈이다. "
           "거래내역(원장) 합계와 잔액이 언제나 같아야 한다.")
    d.save()


# =====================================================================
# 3. 시스템 연결 지도
# =====================================================================
def system_map():
    d = Diagram("03-system-map", "시스템 연결 지도")
    d.text(60, 30, "Rails 앱 · 재고 엔진 · DB · 검증 도구 연결 지도 (AUTH-04 반영)", 28, "#1e1e1e", bold=True)
    d.text(60, 74, "저장소 폴더 기준, 2026-12-17. 굵은 화살표가 요청 한 건의 경로, 점선은 읽기·검증·준비 관계. 오른쪽 열은 운영 도구와 DB 적재 순서.", 16, "#495057")

    zones = []

    def zone(top, bottom, st, label):
        zones.append((top, bottom, st, label))

    GAP = 26
    LX, RX_END = 40, 1640
    # ---------------- Rails ----------------
    r_top = 120
    y = r_top + 50
    h1 = d.card("client", 80, y, 320, "API 호출자", [
        "Authorization: Bearer 토큰",
        "  legacy: 공용 시험 토큰",
        "  user: 검증기가 서명을 확인한 토큰",
        "request_key 는 폼 생성 때 발급,",
        "재전송 때 그대로 (E3)",
    ], "prep")
    h2 = d.card("ctrl", 440, y, 520, "ReceiptsController · Api::BaseController", [
        "POST /api/v1/receipts — RECEIPT_CONFIRM 만 열림",
        "허용 필드: request_key · source_id · effective_date · lines",
        "authenticate!: legacy 는 공용 토큰, user 는 Authenticator 만",
        "  (공용 토큰으로 넘어가는 길 없음 · 검증기 없으면 503)",
        "1MB 제한 · 오류 변환 · 증빙·관리용 HTTP 경로는 없음",
    ], "rails")
    h3 = d.card("gw", 1000, y, 600, "lib/wms — 엔진 연결", [
        "EngineGateway — 엔진을 부르는 유일한 곳",
        "  execute(code, input, principal:) · 시도마다 정책 객체를 새로 만든다",
        "  action_for(CHECK_DISPOSE:MISSING) · 증빙 코드면 evidence·approval 전달",
        "AccessPolicy — legacy 모드의 authorize (설정한 창고:화주만)",
        "BusinessDay — business_day (서버 시계) · Busy — BUSY 판별·재시도",
        "ErrorMapper — 사유 코드 → HTTP 상태",
        "EngineSchema — db/*.sql 을 읽어 표 생성 (마이그레이션 없음)",
    ], "rails")
    y += max(h1, h2, h3) + GAP
    h4 = d.card("auth", 80, y, 480, "인증 — user 모드 (D14)", [
        "WMS_AUTH_MODE = legacy | user (그 밖의 값은 기동 실패)",
        "Authenticator: Bearer → Verifier → (issuer, subject)",
        "  → ACTIVE wms_user → Principal (불변, 토큰 원문 없음)",
        "Auth::Verifier 인터페이스 · TestVerifier(test 환경 전용)",
        "운영 검증기는 미정 · 자동 가입 없음",
    ], "rails", "Invalid 401 · Forbidden 403(미매핑·중지) · Unavailable 503")
    h5 = d.card("pol", 600, y, 520, "권한·감사 — Wms::ExecutionPolicy (D9)", [
        "Roles::MAP — 역할 11개와 action 표 (코드로 관리, D2)",
        "  POLICY_VERSION = auth-v1:<표 해시 12자리>",
        "훅: call · begin_attempt! · authorize_replay!",
        "  · record_replay! · record_success! · record_denied!",
        "verify_approval! — 증빙 승인자 재확인 (APPROVER_RECHECK)",
        "Grants — 매 시도 DB 재조회(캐시 없음) · Audit — INSERT 만",
    ], "rails")
    h6 = d.card("adm", 1160, y, 440, "관리 서비스 (HTTP 경로 없음)", [
        "UserAdmin — 사용자 생성·부여·회수·중지·재활성",
        "  중지 = 열린 부여 전부 회수 (D11) · 서버 시각만 (D12)",
        "EvidenceService — 증빙 등록·승인·취소 + 감사",
        "Bootstrap · bin/wms_bootstrap — 최초 관리자 1회 (D15)",
    ], "rails")
    r_bot = y + max(h4, h5, h6) + 24
    zone(r_top, r_bot, "rails", "Rails 8 앱 — app/wms  (P09-01 · AUTH-04, SQLite)")

    # ---------------- Engine ----------------
    e_top = r_bot + 50
    y = e_top + 50
    h7 = d.card("exe", 80, y, 540, "business_engine.rb · execution_policy.rb", [
        "Executor.call — 창구 배정, ExecutionPolicy.wrap 으로 정책 객체화",
        "  (Proc → Legacy · 훅 5개 갖춘 객체만 통과 · 그 밖은 POLICY)",
        "execute: begin_attempt! → 기존 행이면 authorize_replay! → 재현",
        "  새 명령이면 업무 처리 → record_success! (같은 트랜잭션)",
        "UNIQUE 충돌은 롤백 뒤 새 트랜잭션에서 재현 (replay_after_conflict)",
        "중복 방지 · 영업일 · 잠금 · 단계 실행 · 원장 기록 · 검산(verify)",
    ], "tx")
    h8 = d.card("plan", 660, y, 420, "plan.rb · rules.rb", [
        "Plan.load — YAML 읽기 · 해시 대조 · 형식 검사",
        "FLOWS — 명령 17종의 입력과 Action 순서",
        "ACTIONS — Action별 입력·출력 형식",
        "Rules — 수량 규칙 (순수 계산)",
    ], "tx")
    h9 = d.card("db", 1120, y, 480, "SQLite DB — app/prj001/db/*.sql", [
        "엔진 테이블 7: COMMAND_RECEIPT · WORK_EVENT",
        "  STOCK_LEDGER · STOCK_SLICE · STOCK_COMMITMENT",
        "  STOCK_AVAIL_CTRL · STOCK_HOLD",
        "업무 문서: 도착·검수·반입·작업·출고·출하 · BE_DOC_REQUEST",
        "COUNT_EVIDENCE (15) — 실사 증빙 · approved_grant_id",
        "WMS_USER · SCOPE_GRANT · AUTH_AUDIT (16) — 권한 3표",
        "뷰: v_availability · v_invariant_errors · v_auth_errors",
        "트리거 없음 (ADR-DEV-004, D10) · 적재 순서 …12 → 15 → 16",
    ], "core")
    y += max(h7, h8, h9) + GAP
    h10 = d.card("mods", 80, y, 540, "업무별 모듈", [
        "receipt_document.rb — 다건 반입확정 (scopes 를 정책에 전달)",
        "documents.rb — 문서 등록 10종 (resource :document)",
        "task_actions.rb · shipping.rb — 피킹 · 출하",
        "outbound_changes.rb — 해제·취소·부족·반품 · MISSING 소비",
        "restrictions.rb — 보류·SHORTAGE_COUNT 소비",
        "count_evidence.rb — 증빙 등록·승인(grant_id)·취소·consume!",
    ], "tx")
    h11 = d.card("cfg", 660, y, 420, "app/prj001/config", [
        "scenarios/*.yml — 명령별 단계 (17개)",
        "approved.json — YAML 승인 해시",
        "documents/*.yml · document_manifest.json",
    ], "note")
    h12 = d.card("upg", 1120, y, 480, "bin/auth_upgrade.rb — 기존 DB 업그레이드", [
        "--check: 읽기 전용 보고 (미종결 증빙·숫자 행위자·무결성)",
        "--apply: VACUUM INTO 백업 → 15 재구성 → 16 적재 → 검증",
        "  실패하면 롤백, 원본은 지우지 않음 · 과거 숫자 행위자는",
        "  사용자에 연결하지 않음 (승인 증빙은 근거 NULL로 남아 재승인 필요)",
    ], "lab")
    e_bot = y + max(h10, h11, h12) + 24
    zone(e_top, e_bot, "tx", "재고 엔진 — app/prj001/lib  (A7 V2.6)")

    # ---------------- 검증 ----------------
    v_top = e_bot + 50
    y = v_top + 50
    h13 = d.card("chk", 80, y, 620, "app/prj001/bin/check.rb", [
        "엔진 시험 전체 + EX-007 + 불변식 (invariants)",
        "harness.yml 의 suites — rails(app/wms 109건) · auth(EB01~09 + 업그레이드)",
        "편집 훅 · GitHub Actions CI 가 같은 명령 실행",
        "Rails 시험: 인증 · 정책 · 증빙 · 사용자 관리 · 무결성 (AT01~21, AT16·18 제외)",
    ], "check")
    h14 = d.card("lab", 740, y, 860, "app/labs/ — 격리 실험 (lab_ 테이블 · 메모리 DB)", [
        "p03_04 일별 대사: 마감 잔액 + 당일 증감 = 현재 잔액 대조",
        "review_p05 · review_p06 · p06_b02_review: 독립 검토 반례",
        "auth02 · auth02_review · auth03 · auth04: 권한 설계 격리 검증 (과거 자료, 수정 안 함)",
        "be007: SQLite 파일 DB 두 세션 예약 실험 · PostgreSQL 잠금·성능은 P07·P08 (미검증)",
    ], "lab")
    v_bot = y + max(h13, h14) + 24
    zone(v_top, v_bot, "check", "검증 — 완료 기준은 bin/check.rb 하나")

    # zone backgrounds go behind the cards
    zel, zsvg = [], []
    for top, bottom, st, label in zones:
        n0, m0 = len(d.elements), len(d.svg)
        d.rect(LX, top, RX_END - LX, bottom - top, st, dashed=True)
        d.text(LX + 18, top + 12, label, 17, C[st][1], bold=True)
        zel += d.elements[n0:]
        zsvg += d.svg[m0:]
        del d.elements[n0:]
        del d.svg[m0:]
    d.elements[:0] = zel
    d.svg[:0] = zsvg

    blue = "#1971c2"
    bx = lambda k: d.boxes[k]
    d.arrow("client", "ctrl", "r0.3", "l0.3", color="#343a40")
    d.arrow("ctrl", "gw", "r0.3", "l0.18", color="#343a40")
    d.arrow("ctrl", "auth", "b0.15", "t0.7", label="user 모드: 인증", color=blue)
    d.arrow("gw", "pol", "b0.1", "t0.9", label="시도마다 새 정책 객체", color=blue)
    d.arrow("gw", "adm", "b0.9", "t0.5", color=blue, dashed=True)
    d.arrow("pol", "exe", "b0.3", "t0.6", label="Executor.call(code, input, authorize: 정책 객체,\napproval:, evidence:, business_day:)  ↔  훅 5개 호출",
            color="#343a40", both=True, label_at=(660, bx("pol")[1] + bx("pol")[3] + 24))
    d.arrow("exe", "plan", "r0.3", "l0.3", color=blue)
    d.arrow("plan", "cfg", "b", "t", label="YAML · 해시 대조", color=blue, dashed=True)
    d.arrow("exe", "mods", "b", "t", color=blue)
    d.arrow("exe", "db", "t0.4", "t0.3", label="하나의 트랜잭션으로 읽기·쓰기 (업무 + 성공·재현 감사)", color=blue,
            via=[(80 + 540 * 0.4, e_top + 34), (1120 + 480 * 0.3, e_top + 34)], label_at=(560, e_top + 8))
    d.arrow("adm", "db", "r0.9", "r0.3", label="증빙·부여·감사\n(서비스 트랜잭션)", color="#868e96", dashed=True,
            via=[(1618, bx("adm")[1] + bx("adm")[3] * 0.9), (1618, bx("db")[1] + bx("db")[3] * 0.3)],
            label_at=(1656, bx("db")[1] - 40))
    d.arrow("upg", "db", "t0.5", "b0.5", label="백업 후 재구성", color="#a61e4d", dashed=True)
    d.arrow("chk", "mods", "t0.8", "b0.8", label="시험 실행", color="#6741d9", dashed=True)
    d.arrow("lab", "db", "r0.3", "r0.7", label="같은 DDL을 메모리 DB에\n올려 실험", color="#a61e4d", dashed=True,
            via=[(1632, bx("lab")[1] + bx("lab")[3] * 0.3), (1632, bx("db")[1] + bx("db")[3] * 0.7)],
            label_at=(1656, bx("db")[1] + bx("db")[3] * 0.7))
    d.save()


if __name__ == "__main__":
    flow()
    tables()
    system_map()
