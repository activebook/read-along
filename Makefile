APP := build/ReadAlong.app
BIN := .build/release/ReadAlong

.PHONY: build debug test app run clean

# 发布构建（所有目标：App、命令行工具、Core 库）
build:
	swift build -c release

# 调试构建
debug:
	swift build

# 单元测试 + 集成测试（集成测试需要样本路径环境变量，见 docs/TESTING.md）
test:
	swift test

# 打包成可直接双击的 .app（开发签名，非沙盒）
app: build
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(BIN) $(APP)/Contents/MacOS/ReadAlong
	cp Support/Info.plist $(APP)/Contents/Info.plist
	touch $(APP)

# 打包并启动
run: app
	open $(APP)

clean:
	rm -rf $(APP) .build
