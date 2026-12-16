# DB-001 실행 기록

실행 환경: Python sqlite3 메모리 DB, Oracle DDL의 타입/날짜 표현을 호환 변환하여 같은 DML로 검증. Oracle 19c 실행 아님. SQLite의 NULL 복합 UK 및 잠금은 Oracle과 다르므로 제외.

```text
A8: 12 state vectors and invariant checks PASS
A8: reject negative stock PASS
A8: reject overallocated PASS
A8: reject wrong stage/null PASS
A8: reject duplicate request PASS
A8: reject wrong commitment slice PASS
A8: injected mismatch and rollback PASS
B7: 12 state vectors and invariant checks PASS
B7: reject negative stock PASS
B7: reject overallocated PASS
B7: reject wrong stage/null PASS
B7: reject duplicate request PASS
B7: reject wrong commitment slice PASS
B7: injected mismatch and rollback PASS
A8/B7: identical 12 state vectors and normalized ledger rows PASS
```

실측하지 않음: Oracle 문법 컴파일, Oracle 동시성, 부하, 어댑터, 월마감, 외부 업무 증빙 및 역분개 한도.
