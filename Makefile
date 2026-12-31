# Atajos. Cada uno llama a un guion de Scripts/, que es donde está explicado. Ver docs/COMPILAR.md.
# Shortcuts. Requirements and details: README.md#build-from-source

.DEFAULT_GOAL := help
.PHONY: help build run test preview screenshots release

help: ## Esta lista / This list
	@awk -F ':.*## ' '/^[a-z]+:.*## / { printf "  make %-12s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

build: ## Compila Presto / Build Presto
	@Scripts/build.sh Release --publica

# Dos pasos: así, si la compilación falla, se ve por qué y no se abre nada.
run: build ## Compila y abre Presto / Build and open Presto
	@open build/publica/Build/Products/Release/Presto.app

test: ## Pasa las pruebas / Run the tests
	@swift test --package-path Packages/PrestoKit

preview: ## La interfaz con datos inventados, sin cuenta / The UI with made-up data, no account
	@PRESTO_PREVIEW_ARTWORK=generated swift run --package-path Packages/PrestoKit UIPreview

screenshots: ## Rehace las capturas del README / Regenerate the README screenshots
	@Scripts/screenshots.sh

release: ## Prepara el zip, sin publicarlo / Package it, unpublished: make release VERSION=0.1.0
	@Scripts/release.sh $(VERSION)
