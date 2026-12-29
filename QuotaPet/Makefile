.PHONY: app run demo demo-panel demo-video dump check previews relay-previews install release clean

APP := build/QuotaPet.app

# 关掉正在运行的 QuotaPet，并等它真正退出（最多 5 秒）：刚杀掉就 open，系统还没把旧进程清掉，open 会报 error -600
QUIT = pkill -x QuotaPet; for i in $$(seq 25); do pgrep -x QuotaPet >/dev/null || break; sleep 0.2; done
# 打开 App；刚换掉 App 文件时系统偶尔还没认出新的，失败了等一秒再试一次。用法：$(call OPEN,App 路径,参数)
OPEN = open $(1) $(2) || { sleep 1; open $(1) $(2); }

# 打包成 build/QuotaPet.app
app:
	./scripts/build-app.sh

# 打包并启动（先关掉正在运行的）
run: app
	@$(QUIT)
	$(call OPEN,$(APP))

# 演示模式：假数据，75 秒看完宠物的所有状态
demo: app
	@$(QUIT)
	$(call OPEN,$(APP),--args --demo)

# 正常模式新界面的演示：假数据，单独一个小窗口，不影响正在运行的 QuotaPet
demo-panel:
	swift run -c release QuotaPet --demo-panel

# 把新界面的演示录成中英文两段视频到 build/demo（假数据，只录自己的窗口）
demo-video:
	swift build -c release --product QuotaPet
	"$$(swift build -c release --show-bin-path)/QuotaPet" --record-panel-demo build/demo/panel-zh.mp4 --demo-language zh-Hans
	"$$(swift build -c release --show-bin-path)/QuotaPet" --record-panel-demo build/demo/panel-en.mp4 --demo-language en

# 列出三家官方查看入口
dump:
	swift run -c release QuotaPet --dump

# 自检
check:
	swift run QuotaPetChecks
	swift test
	python3 scripts/check-shell-integration.py
	python3 scripts/check-legacy-imports.py

# 把宠物、菜单栏、面板渲染成 PNG 到 build/previews
previews:
	swift run -c release QuotaPet --render-previews build/previews

# 双宠接力 + 面板顶部信息的三张预览图（只用合成数据）到 build/previews
relay-previews:
	swift run -c release QuotaPet --render-relay-previews build/previews

# 装到 ~/Applications；启动方式由用户在菜单中选择，不自动注册登录项
install: app
	@$(QUIT)
	mkdir -p ~/Applications
	rm -rf ~/Applications/QuotaPet.app
	cp -R $(APP) ~/Applications/
	$(call OPEN,~/Applications/QuotaPet.app)

# 发 GitHub Release 用：Apple 芯片 + Intel 通用版，压成 build/QuotaPet-<版本>.zip（版本号取 Info.plist）
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
# 打包前：版本号要读得出来，QuotaPet/ 下不能有没提交的改动（发出去的包要和某次提交对得上）。
# 打完包再查一遍最终的压缩包（解开来查文件名和内容，规则和提交钩子共用 ../.githooks/privacy-scan.sh）：
# 不能有本机绝对路径、真实数据、截图、不在清单里的文件（仓库是公开的，Release 谁都能下载）
release:
	@if [ -z "$(VERSION)" ]; then echo "❌ 读不出 Resources/Info.plist 里的版本号"; exit 1; fi
	@if [ -n "$$(git status --porcelain -- .)" ]; then git status --short -- .; echo "❌ 上面这些改动还没提交，先提交再打包"; exit 1; fi
	UNIVERSAL=1 ./scripts/build-app.sh
	rm -f build/QuotaPet-$(VERSION).zip
	ditto -c -k --norsrc --noextattr --keepParent $(APP) build/QuotaPet-$(VERSION).zip
	@./scripts/check-release-archive.sh build/QuotaPet-$(VERSION).zip
	shasum -a 256 build/QuotaPet-$(VERSION).zip

clean:
	rm -rf .build build
