# GIT-04 · AI 개발 오케스트레이터 문서 연결

2026-12-20 · [지식 지도](../wiki/index.md) · [프로젝트 안내](../wiki/아키텍처/AI개발오케스트레이터.md) · [개발현황](../wiki/프로젝트관리/개발현황.md)

## 조치와 근거

기존 PRJ-001 문서는 초기 설계와 시험을 설명한다. 사용자의 GIT-01~07 일괄 승인에 따라 지식 지도 상단과 기존 안내 글에 후속 프로젝트의 기본 브랜치를 연결했다. 자동 생성 현황판 영역은 유지했다.

- [PRJ-002 최신 위키 · 접근 권한 필요](https://github.com/smg10djr/PRJ-002/blob/main/docs/wiki/index.md)
- [PRJ-002 PR #1](https://github.com/smg10djr/PRJ-002/pull/1) · [main 병합 기록](https://github.com/smg10djr/PRJ-002/commit/1452702a574b9132cdd705f7ef9144ebeb7fd82e)

## 재확인 방법과 한계

1. PRJ-001 main에서 지식 지도 → AI 개발 오케스트레이터 안내 → 연결 점검 결과를 연다. 로컬에서는 git ls-files -- docs/wiki docs/50-results 로 대상 경로를 확인할 수 있다.
2. 연결된 GitHub 계정으로 PRJ-002의 main에서 README.md와 docs/wiki/index.md를 확인한다. 접근 권한이 없는 계정은 404가 표시될 수 있다.
3. 지식 지도와 오케스트레이터 안내의 기존 상대 경로를 GitHub 파일과 대조하고 PDF 두 건은 바이너리로 확인했다. 외부 서비스 로그인이나 모든 독자의 접근 권한은 검증 범위 밖이다.

독립 검토는 별도로 수행하지 않았다. PRJ-001 업무 기능, DB, CI 설정을 변경하지 않았고 업무 회귀시험 결과를 새로 산정하지 않았다. 문서 담당자는 경로 변경 시 양쪽 링크를 다시 확인한다.
