# HTMLBubbles tests

The tests link TelegramCore, which needs the prebuilt mozjpeg that Xcode links into the app:

```sh
swift build --build-tests -Xlinker ../../core-xprojects/Mozjpeg/build/arm64/libjpeg.a
swift test --skip-build
```

The demo chats' widgets and scripted conversations live in `Fixtures/` and ship only with the tests; the app bundles none of them. `DemoFixtures.install()` points `HTMLDemoCatalog` at them.

Some tests need what only an awake, unlocked display gives: `requestAnimationFrame` (the twidget renderer's
`WidgetFrameClock` is a CVDisplayLink, and it ticks only while the window is visible on screen) and window captures of
what was composited (`BotDocumentAnimationTests`, `RedTeamRendererTests.testNothingPaintsOutsideTheWidget`, the
highlight check of `WidgetTextSelectionWindowTests`). `OnScreenDisplay.swift` checks the main display (asleep, not
active), the session (locked, not on the console) and whether a CVDisplayLink of the active displays sends frames; when
one of them fails these checks skip and name it. The rest of those tests (layout, script output, selection) still runs.
`testExhaustionStallsStayBounded` lays out the CJK and Devanagari text of its frame-driven cases first, so the legit
cases after them measure the same warm text system whether or not the display sends frames.

The six `Fixtures/widget-sandbox/showcase/3d` widgets mirror widget-sandbox's
`corpus/showcase/3d` sources. The cat supports mouse X/Y rotation, with
vertical touch gestures still reserved for the chat. The existing recursive widget catalog discovers
them after `DemoFixtures.install()`. They draw projected geometry through canvas
2D and need no native 3D extension. Keep the fixture copies byte-identical to
the sandbox originals. Authoring and manual-check steps are in the upstream
folder's README; `showcase-3d.test.ts` covers payloads, storage and cancellation.
