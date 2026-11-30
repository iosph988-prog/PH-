# HuuTien Mods — inventário dos recursos públicos

Este pacote reúne os arquivos estáticos públicos encontrados e referenciados pela página do [HuuTien Mods][1], incluindo HTML, JavaScript, CSS, fontes, mídia, recursos externos vinculados, manifesto compactado, dados descompactados e arquivos `export-*.bin` copiados como dados opacos. O inventário registra URLs, tamanhos, hashes e resultados; `texture-map.json` relaciona os registros de imagem do manifesto aos caminhos locais.

Foram obtidas 291 respostas HTTP 200; o manifesto GZIP também foi descompactado para análise das referências de imagem. O pacote contém 295 arquivos. As 267 imagens WebP presentes foram validadas pela assinatura RIFF/WEBP (267 válidas), e o GIF local também foi validado (1 válido).

O manifesto apresenta 298 registros de imagem, com 274 URLs únicas. 17 registros sem arquivo local correspondem a 14 URLs de runtime que responderam 404. Dois outros recursos de marca referenciados pelo HTML também responderam 404. Os detalhes estão em `missing-assets.json` e nos campos de erro de `inventory.json`.

O JavaScript enumera 160 IDs candidatos a miniaturas e os caminhos correspondentes também responderam 404. No arquivo baixado, porém, a função que construiria esses caminhos não é chamada, e a função de imagem efetivamente usada retorna um fragmento vazio. Esses caminhos são documentados como candidatos não funcionais, não como imagens que o site público realmente disponibiliza.

A coleta foi estática: nenhum JavaScript do site foi executado, nenhum botão de geração de MOD foi acionado e nenhum endpoint de API ou socket foi invocado. Os dois arquivos `export-*.bin` permanecem opacos e não foram executados. Este ZIP é um espelho dos recursos públicos encontrados e referenciados; não contém o repositório original, backend, banco de dados nem conteúdo privado ou não publicado que não esteja exposto pela página.

[1]: https://mod.huutien.store/ "Página inicial pública do HuuTien Mods"
