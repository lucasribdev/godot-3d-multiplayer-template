# Pendências de licença dos assets

A revisão partiu do commit `51b2614`. A licença [MIT do projeto](../LICENSE) cobre o código. As atribuições de terceiros estão em [personagem](../assets/characters/player/ATTRIBUTIONS.md), [ambiente](../assets/environment/ATTRIBUTIONS.md) e [itens](../assets/items/ATTRIBUTIONS.md).

| Arquivo | Evidência encontrada | Pendência antes de redistribuir |
| --- | --- | --- |
| `assets/fonts/Kurland.ttf` | Os metadados do TTF e a [página da GGBotNet](https://ggbot.itch.io/kurland-font) identificam a licença SIL Open Font License 1.1. O arquivo entrou no commit `cf3335d`. A árvore do projeto contém o TTF e seu arquivo `.import`, sem uma cópia separada da licença. | Recuperar o aviso de copyright e o texto da licença do pacote original da versão incluída, preservando-os na distribuição. |
| `icon.png` | O histórico registra a inclusão em `1a0661d` e a atualização em `6c98d5e`. `project.godot` usa o arquivo como ícone. O histórico e os arquivos de atribuição consultados não identificam a autoria ou a licença específica do asset. | Confirmar a procedência e documentar autor, fonte e permissão de redistribuição. |
| `assets/ui/close.svg` | O arquivo entrou no commit `b201b16`. O SVG contém a geometria e os parâmetros visuais. A árvore e o histórico consultados não registram créditos ou licença específica do ícone. | Confirmar a procedência e documentar autor, fonte e permissão de redistribuição. |

Para reproduzir a inspeção, use `git log --follow -- CAMINHO` para cada arquivo e consulte os metadados de nome do TTF. O autor de um commit identifica quem registrou o arquivo no Git. A liberação dos três assets depende das evidências de origem e dos avisos acima.
