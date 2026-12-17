"""PRJ-001 SQLite 스키마 → Mermaid ERD 생성기.

  python3 tools/schema_erd.py          # docs/25-model/PRJ-001-SQLite-Schema-ERD.md 를 다시 쓴다
  python3 tools/schema_erd.py --check  # 문서가 현재 DDL과 같은지 확인만 한다 (다르면 종료코드 1)

app/prj001/db 의 DDL을 app/wms/lib/wms/engine_schema.rb 와 같은 파일·순서로 메모리 SQLite에
올린 뒤 PRAGMA table_info / foreign_key_list 로 읽는다. DDL 파일은 읽기만 한다.
SQL 텍스트를 직접 해석하지 않으므로 복합 외래키·부분 인덱스도 SQLite가 이해한 그대로 나온다.
"""
from pathlib import Path
import sqlite3
import sys

ROOT = Path(__file__).resolve().parents[1]
DDL = ROOT / "app/prj001/db"
# app/wms/lib/wms/engine_schema.rb FILES 와 같은 목록·순서
FILES = ["01_schema", "02_lab", "03_masters", "07_documents", "10_shipping", "12_ex007", "15_count_evidence", "16_auth"]
OUT = ROOT / "docs/25-model/PRJ-001-SQLite-Schema-ERD.md"

ENGINE = ["command_receipt", "work_event", "stock_ledger", "stock_slice",
          "stock_commitment", "stock_avail_ctrl", "stock_hold"]
# 그림을 나눠 보는 묶음. 어느 묶음에도 없는 테이블은 "기타"로 간다.
GROUPS = [
    ("엔진 핵심 (재고 원장·잔액·확보·보류)", ENGINE + ["be_period"]),
    ("반입 (입고 예정 → 도착 → 검수 → 반입확정 → 적치)",
     ["inbound_order", "inbound_line", "arrival", "arrival_line", "inspection", "receipt",
      "receipt_line", "custody_movement", "warehouse_task", "warehouse_task_line", "stock_slice"]),
    ("반출 (출고 → 확보 → 피킹 → 검수 → 출하) · 부족·실사",
     ["outbound_order", "outbound_line", "stock_commitment", "outbound_check", "check_action",
      "shipment", "shipment_line", "ship_check_use", "shortage_entry", "count_evidence",
      "stock_hold", "stock_slice", "work_event"]),
]


def load():
    db = sqlite3.connect(":memory:")
    db.create_function("trunc", 1, lambda v: v)  # CHECK 식에만 쓰인다. 행을 넣지 않으므로 값은 무관.
    for name in FILES:
        db.executescript((DDL / f"{name}.sql").read_text(encoding="utf-8"))
    tables = [r[0] for r in db.execute(
        "select name from sqlite_master where type='table' and name not like 'sqlite_%' order by name")]
    views = [r[0] for r in db.execute("select name from sqlite_master where type='view' order by name")]
    info = {}
    for t in tables:
        cols = db.execute(f"pragma table_info('{t}')").fetchall()  # cid,name,type,notnull,dflt,pk
        fks = db.execute(f"pragma foreign_key_list('{t}')").fetchall()  # id,seq,table,from,to,...
        uniq = set()
        for idx in db.execute(f"pragma index_list('{t}')").fetchall():  # seq,name,unique,origin,partial
            if idx[2] and not idx[4]:
                names = [r[2] for r in db.execute(f"pragma index_info('{idx[1]}')")]
                if len(names) == 1 and names[0]:
                    uniq.add(names[0])
        fk_groups = {}
        for f in fks:
            fk_groups.setdefault(f[0], {"table": f[2], "cols": []})["cols"].append((f[3], f[4]))
        info[t] = {"cols": cols, "fks": list(fk_groups.values()), "uniq": uniq}
    return info, views


def mtype(t):
    t = (t or "any").lower()
    return {"integer": "int", "text": "text", "date": "date", "datetime": "datetime"}.get(
        t, t.replace("(", "_").replace(",", "_").replace(")", "").replace(" ", "_"))


def entity(name, meta):
    fkcols = {c for g in meta["fks"] for c, _ in g["cols"]}
    lines = [f"    {name.upper()} {{"]
    for _, col, typ, notnull, _, pk in meta["cols"]:
        keys = []
        if pk:
            keys.append("PK")
        if col in fkcols:
            keys.append("FK")
        if col in meta["uniq"] and not pk:
            keys.append("UK")
        key = " " + ", ".join(keys) if keys else ""
        note = "" if notnull or pk else ' "null"'
        lines.append(f"        {mtype(typ)} {col}{key}{note}")
    lines.append("    }")
    return lines


def relations(info, names):
    out = []
    seen = set()
    for t in names:
        for g in info[t]["fks"]:
            target = g["table"]
            if target not in names:
                continue
            cols = ",".join(c for c, _ in g["cols"])
            k = (t, target, cols)
            if k in seen:
                continue
            seen.add(k)
            nullable = any(c[1] in cols.split(",") and not c[3] and not c[5] for c in info[t]["cols"])
            left = "|o" if nullable else "||"
            out.append(f'    {target.upper()} {left}--o{{ {t.upper()} : "{cols}"')
    return out


def diagram(info, names):
    names = [n for n in dict.fromkeys(names) if n in info]
    lines = ["```mermaid", "erDiagram"]
    for n in names:
        lines += entity(n, info[n])
    lines += relations(info, names)
    lines.append("```")
    return lines


def render():
    info, views = load()
    grouped = {n for _, g in GROUPS for n in g}
    rest = [t for t in info if t not in grouped]
    doc = [
        "---",
        "project: PRJ-001",
        "id: PRJ-001-SQLite-Schema-ERD",
        "status: generated",
        "source: app/prj001/db/*.sql",
        "generator: tools/schema_erd.py",
        "---",
        "# PRJ-001 SQLite 스키마 ERD (자동 생성)",
        "",
        "> 이 문서는 `python3 tools/schema_erd.py` 가 만든다. **직접 고치지 않는다.** DDL이 바뀌면 다시 실행하고, "
        "`--check` 로 문서와 DDL이 같은지 확인한다.",
        "> 입력은 `app/wms/lib/wms/engine_schema.rb` 와 같은 순서의 DDL "
        + " → ".join(f"`{f}.sql`" for f in FILES) + " 이다. "
        "`03_seed`·`bridge` 등 단계 시험용 파일은 넣지 않는다.",
        "> 관계선은 SQLite가 인식한 외래키 그대로다. `||` 는 필수, `|o` 는 NULL 허용 외래키, 라벨은 FK 컬럼이다. "
        "`UK` 는 단일 컬럼 유일 제약만 표시한다(복합 UK·부분 인덱스는 DDL 참고).",
        "> 설계 기준 ERD는 [통합 ERD V2.4](PRJ-001-Integrated-ERD-v2.4.md), 엔진 구조 설명은 "
        "[재고 엔진 내부 구조도](PRJ-001-Engine-Structure.md) 를 본다.",
        "",
        f"테이블 {len(info)}개 (엔진 테이블 {len(ENGINE)}개 포함), 뷰 {len(views)}개.",
        "",
    ]
    for i, (title, names) in enumerate(GROUPS, 1):
        doc += [f"## {i}. {title}", ""] + diagram(info, names) + [""]
    if rest:
        doc += [f"## {len(GROUPS) + 1}. 기준 정보·실습 보조", ""] + diagram(info, rest) + [""]
    doc += ["## 전체 테이블 목록", "", "| 테이블 | 컬럼 수 | 외래키 대상 |", "|---|---:|---|"]
    for t in info:
        targets = ", ".join(sorted({g["table"] for g in info[t]["fks"]})) or "-"
        mark = " (엔진)" if t in ENGINE else ""
        doc.append(f"| `{t}`{mark} | {len(info[t]['cols'])} | {targets} |")
    doc += ["", "## 뷰", "", ", ".join(f"`{v}`" for v in views), ""]
    return "\n".join(doc)


if __name__ == "__main__":
    text = render()
    if "--check" in sys.argv:
        same = OUT.exists() and OUT.read_text(encoding="utf-8") == text
        print("ERD up to date" if same else f"ERD out of date: run python3 tools/schema_erd.py")
        sys.exit(0 if same else 1)
    OUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)}")
