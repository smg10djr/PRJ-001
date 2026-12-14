from pathlib import Path
import hashlib, re, sys

ROOT = Path(__file__).resolve().parents[1]
PINS = {
    "docs/30-decisions/ADR-002.md": "3d70551d668bfc6f2d09f57029ddaebf83cd0cf8d2647e7d9884026b66b4e0e8",
    "docs/20-spec/REQ-002.md": "f2d2505fe9079b2a69a52669aa28452d46b7922174a25690e64e8e944b14f2e0",
    "docs/25-model/INBOUND-ERD-v1.2.md": "19cceaccf1059254250550c5b39bd44bce5d7f3b781e791588c1e5bfee4dd92f",
    "docs/25-model/INBOUND_ORDER.md": "70011d8a687a13b3d5349ac5fb40d60a9a2eb0be7cef6e14fe9481d9efcb1929",
    "docs/25-model/INBOUND_LINE.md": "680ef4cd992949608db0daee8e9da0e136123fe01892121b34a83f73ebb1babf",
    "docs/25-model/ARRIVAL.md": "9c79a1e1ff48bb97b6694041240f4134e7c8f4813687fb38e1a43455c6b481d0",
    "docs/25-model/ARRIVAL_LINE.md": "3ae755efdbbda9ec6f885ea7b561943c6a7084638790938ef54e25a052faacb6",
    "docs/25-model/INSPECTION.md": "5e73cadd42224d0a049fff5a9ec9b1d946bfe3a42a149fd84837c5401f18d613",
    "docs/25-model/RECEIPT.md": "7fc16ae02885d85c367a89066508b13fb5a4ebb6d2de4c4766aff77d5c064b27",
    "docs/25-model/RECEIPT_LINE.md": "6bd4ef7d2ab48c273cc84ccdb4a822938c9c70996c8e3371dcb4b355248cf963",
    "docs/25-model/CUSTODY_MOVEMENT.md": "10400df31044f38c1d2b2b8e9c2d6396661836c5ae38b5540870d221cf8edeea"
}
OUT = ROOT/'docs/50-results/INBOUND-ERD-check-v1.2.md'

def stop(reason):
    sys.exit('BLOCK '+reason)

def read(path):
    if path.resolve() != path or not path.is_file():
        stop('missing or linked file '+str(path))
    return path.read_text(encoding='utf-8-sig')

def render():
    data = {}
    for name, digest in PINS.items():
        s = read(ROOT/name)
        header = s.split('---',2)[1].splitlines() if s.startswith('---\n') else []
        keys = ['status: approved','project: PRJ-001','version: "1.2"']
        if name.endswith('/ADR-002.md'):
            keys.append('scope: inbound-logical-model')
        for key in keys:
            if key not in header:
                stop(name+' expected '+key)
        if hashlib.sha256(s.encode()).hexdigest()!=digest:
            stop(name+' differs from V1.2')
        data[Path(name).stem]=s
    adr, req, model, *cards = data.values()
    rows = re.findall(r'^\|\[\[(\w+)\]\]\|([^|]+)\|([^|]+)\|$',model,re.M)
    if [r[0] for r in rows]!=list(data)[3:]:
        stop('entity list')
    graph = re.search(r'```mermaid.*?```',model,re.S)[0]
    rules = req[req.index('|규칙'):req.index('## 같은 요청')].strip()
    parts = ['---\nproject: PRJ-001\nstatus: generated\nsource_decision: ADR-002\nsource_version: "1.2"\nscope: inbound-logical-model\n---',
             '# 반입 논리 ERD V1.2 검토본','[[ADR-002]] · [[REQ-002]] · [[INBOUND-ERD-v1.2]]\n\n구현 승인 제외. 수정은 원본에서 진행한다.',
             '## 관계도', graph, '## 업무 규칙', rules,'## 속성 사전']
    for (key, title, meaning), card in zip(rows,cards):
        table = re.search(r'^\|속성[^\n]*(?:\n\|[^\n]*)+',card,re.M)[0]
        parts.extend(['### [['+key+']] · '+title,meaning,table])
    parts.extend(['## 승인 경계',adr.split('## 적용 경계')[1].strip(),'## 입력 파일과 SHA-256',
                  '\n'.join('- '+n+' `'+h+'`' for n,h in PINS.items())])
    return '\n\n'.join(parts)+'\n'

def main():
    if sys.argv[1:] not in (['build'],['check']):
        stop('use build or check')
    expected = render()
    if OUT.resolve()!=OUT:
        stop('linked output')
    if sys.argv[1]=='build' and not OUT.exists():
        OUT.parent.mkdir(parents=True,exist_ok=True)
        with OUT.open('x',encoding='utf-8',newline='\n') as f:
            f.write(expected)
    if read(OUT)!=expected:
        stop('generated ERD differs, preserve it and review')
    print('PASS 11 sources / 8 entities / ERD matches')
    print('IMPLEMENTATION NOT AUTHORIZED by ADR-002')

if __name__=='__main__':
    main()
