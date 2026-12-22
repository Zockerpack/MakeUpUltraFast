NAME    := MakeUpUltraFast
VERSION := $(shell sed -n 's/^## Version: *//p' README.md)
BUILD   := build
ZIP     := $(BUILD)/$(NAME)-$(VERSION).zip
FILES   := shaders LICENSE Credits README.md
SOURCES := $(shell find $(FILES) -type f)

.PHONY: all zip clean

all: zip

zip: $(ZIP)

$(ZIP): $(SOURCES)
	@mkdir -p $(BUILD)
	rm -f $@
	zip -r -9 -q $@ $(FILES) -x '*/.directory' '*.DS_Store' '*~'
	@echo "Created $@"

clean:
	rm -rf $(BUILD)
