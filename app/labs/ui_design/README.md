# WMS 화면 시안 (UI-DESIGN-01)

`index.html`을 브라우저로 연다. 서버와 DB를 쓰지 않고, 새로고침하면 예시 자료가 처음으로 돌아간다. 글꼴(Pretendard)은 jsDelivr에서 받으며 인터넷이 없으면 맑은 고딕으로 나온다. AG Grid는 `app/wms/vendor`의 파일을 그대로 읽으므로 폴더 위치를 옮기지 않는다.

|파일|내용|
|---|---|
|`ui.src.css`|daisyUI 테마 `wms`(밝은 화면), `wms-dark`(어두운 화면)와 보정 규칙|
|`ui.css`|위 파일을 제품의 Tailwind로 빌드한 결과. 직접 고치지 않는다|
|`app.js`|화면. 목록은 AG Grid, 나머지는 daisyUI 클래스|
|`model.js`|예시 자료와 단순화한 수량 규칙|
|`icons.js`|Lucide 0.460.0 아이콘 29개(ISC)|

화면 클래스를 고친 뒤 `app/wms`에서 빌드한다.

```
bundle exec tailwindcss -i ../labs/ui_design/ui.src.css -o ../labs/ui_design/ui.css --minify
```

제품 화면(`app/wms`)은 바꾸지 않았다. 수량 규칙은 화면을 보여 주려고 단순화한 것이라 구현 근거로 쓰지 않는다. 참조한 화면, 확인 결과, 정할 것은 [결과서](../../../docs/50-results/PRJ-001-UI-DESIGN-01-result.md)에 있다.
