SHELL := /bin/bash
APP := app

.PHONY: help setup run run-web gen analyze format test test-core test-ui test-integration test-interop test-perf bench coverage check check-catches smoke smoke-crypto smoke-features seed-demo \
	build-linux win-build win-run win-shot build-web apk verify-apk fonts check-secrets hooks clean

help:
	@echo "det — Matrix 客户端"
	@echo "  make setup         安装依赖"
	@echo "  make run           Linux 桌面调试"
	@echo "  make run-web       Web 调试（Chrome）"
	@echo "  make gen           生成国际化代码"
	@echo "  make check         格式、分析、测试、敏感串扫描"
	@echo "  make analyze       静态检查"
	@echo "  make test          全部单元/组件/集成测试"
	@echo "  make test-core     L1 核心协议与状态机测试"
	@echo "  make test-ui       L2 组件与页面交互测试"
	@echo "  make test-integration L3 端到端 Mock Homeserver 集成测试"
	@echo "  make test-interop  真实 Docker Matrix Synapse 互操作测试"
	@echo "  make check-catches 静默 catch (_) 静态门禁检查"
	@echo "  make test-perf     L5 引擎热点与大规模 UI 性能基准测试"
	@echo "  make bench         运行 Dart VM 协议基准 + UI 规模基准并校验性能预算"
	@echo "  make coverage      采集 LCOV 覆盖率并运行分层覆盖率门禁"
	@echo "  make smoke          用 .env.local 做一次无界面登录冒烟测试"
	@echo "  make smoke-crypto   验证 E2EE 身份（先 make build-linux 前的 debug 构建）"
	@echo "  make smoke-features 在线验证设备/目录/置顶/推送规则/加入规则/屏蔽等 Matrix API"
	@echo "  make seed-demo     在测试服务器上造一个带图片/表情回应的房间"
	@echo "  make build-linux   构建 Linux release"
	@echo "  make build-windows 构建 Windows release（仅 Windows）"
	@echo "  make win-build     在 Windows 侧本地构建（Windows Flutter + MSVC）"
	@echo "  make win-run       在 Windows 侧 flutter run，可热重载"
	@echo "  make win-shot      截取 Windows 的 det 窗口"
	@echo "  make build-web     构建 Web release"
	@echo "  make apk           构建 Android release"
	@echo "  make fonts         重新下载并子集化字体"
	@echo "  make check-secrets 扫描本地敏感字符串"
	@echo "  make hooks         安装 git pre-commit 钩子"

setup:
	cd $(APP) && flutter pub get
	cd $(APP) && flutter gen-l10n

run:
	cd $(APP) && flutter run -d linux

run-web:
	cd $(APP) && flutter run -d chrome

gen:
	cd $(APP) && flutter gen-l10n

analyze:
	cd $(APP) && flutter analyze

check:
	cd $(APP) && files=$$(find lib test tool -name '*.dart' ! -name 'app_localizations*.dart') && \
		dart format --output=none --set-exit-if-changed $$files
	cd $(APP) && flutter analyze
	python3 scripts/check-silent-catches.py --self-test
	python3 scripts/check-silent-catches.py --root app/lib --max-allowed 0
	python3 scripts/check-claims.py --self-test
	python3 scripts/check-claims.py --require-pinned-actions
	python3 scripts/extract-changelog.py --self-test
	cd $(APP) && flutter test
	./scripts/check-secrets.sh

check-catches:
	python3 scripts/check-silent-catches.py --self-test
	python3 scripts/check-silent-catches.py --root app/lib --max-allowed 0

test-interop:
	./scripts/start-synapse-interop.sh
	cd $(APP) && DET_INTEROP_HOMESERVER=http://127.0.0.1:8008 flutter test --reporter expanded test/interop/synapse_interop_test.dart; \
		rc=$$?; docker rm -f det-interop-synapse >/dev/null 2>&1 || true; exit $$rc

format:
	cd $(APP) && dart format lib test tool

test:
	cd $(APP) && flutter test

test-core:
	cd $(APP) && flutter test test/core/ test/sliding_sync_test.dart test/accounts_test.dart test/sso_session_test.dart test/slash_commands_test.dart test/desktop_updater_test.dart

test-ui:
	cd $(APP) && flutter test test/chat/ test/rooms/ test/settings/ test/search/ test/login/ test/markdown_text_test.dart test/theme_test.dart test/login_page_test.dart test/l10n_test.dart

test-integration:
	cd $(APP) && flutter test test/integration/

test-perf:
	cd $(APP) && flutter test test/perf/

bench:
	cd $(APP) && dart run tool/bench_protocol.dart --check --markdown
	cd $(APP) && flutter test test/perf/benchmarks_test.dart

coverage:
	cd $(APP) && flutter test --coverage
	python3 scripts/check-coverage.py --lcov $(APP)/coverage/lcov.info --min-overall 52 --min-core 56 --min-ui 72

smoke:
	@set -a && source .env.local && set +a && cd $(APP) && dart run tool/smoke_login.dart

seed-demo:
	@set -a && source .env.local && set +a && cd $(APP) && \
		DET_VODOZEMAC_LIB=build/linux/x64/debug/bundle/lib/ \
		dart run tool/seed_demo.dart

smoke-crypto:
	@set -a && source .env.local && set +a && cd $(APP) && \
		DET_VODOZEMAC_LIB=build/linux/x64/debug/bundle/lib/ \
		dart run tool/smoke_crypto.dart

smoke-features:
	@set -a && source .env.local && set +a && cd $(APP) && dart run tool/smoke_features.dart

build-linux:
	cd $(APP) && flutter build linux --release

build-windows:
	cd $(APP) && flutter build windows --release

win-build:
	powershell.exe -NoProfile -ExecutionPolicy Bypass -File tool/windows-build.ps1 -Mirror

win-run:
	powershell.exe -NoProfile -ExecutionPolicy Bypass -File tool/windows-build.ps1 -Run -Mirror

win-shot:
	cp tool/capture-window.ps1 /mnt/c/Users/vaaan/AppData/Local/Temp/
	powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\Users\vaaan\AppData\Local\Temp\capture-window.ps1'

build-web:
	cd $(APP) && flutter build web --release --no-wasm-dry-run --no-web-resources-cdn

apk:
	@build_num=$$(git rev-list --count HEAD); \
	cd $(APP) && ORG_GRADLE_PROJECT_requireReleaseSigning=true flutter build apk --release --build-number=$$build_num
	./scripts/verify-apk-signing.sh

verify-apk:
	./scripts/verify-apk-signing.sh

fonts:
	./tool/fetch_fonts.sh

check-secrets:
	./scripts/check-secrets.sh

hooks:
	git config core.hooksPath .githooks
	@echo "pre-commit 已启用"

clean:
	cd $(APP) && flutter clean
