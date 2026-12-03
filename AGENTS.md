# Trabalho no template cooperativo

## Repositório e colaboração

- Use `lucasribdev/godot-3d-multiplayer-template` para código, issues e PRs. O repositório `devmoreir4/godot-3d-multiplayer-template` serve de referência.
- No OpenBot, o clone-base fica em `/data/OpenBot/Shared/godot-3d-multiplayer-template`. Use uma branch e um diretório de trabalho por tarefa, por exemplo `git fetch origin` e `git worktree add -b dev/42-inventario ../godot-work-42-inventario origin/main`, executados a partir do clone-base. Combine previamente edições nas mesmas cenas ou scripts.
- Compartilhe a instalação de ferramentas e mantenha `.godot/` separado por diretório de trabalho. O servidor usa UDP 8080. Encerre o servidor manual antes de rodar a validação no mesmo ambiente.
- Use Godot e GDScript conforme `CONTRIBUTING.md`. Reutilize os sistemas existentes. Mantenha ENet em `scripts/autoload/network.gd` e preserve a separação entre regras de gameplay e transporte. Valide dados e autoridade das chamadas de rede no lado responsável pelo estado. Integração Steam exige autorização.
- Preserve arquivos `.uid` e atribuições. Para novos assets do Blender, use GLB e revise escala, orientação e arquivos `.import`. Consulte [pendências de licença](docs/asset-license-audit.md).

## Ferramentas

Use **Godot 4.7-stable** oficial, revisão em `tools/godot-version`, e **gdtoolkit 4.5.0**. Em Linux x86_64 com CPython 3.12 ou 3.13, o instalador verifica as somas SHA-256 dos arquivos baixados e instala sem privilégios administrativos.

```bash
bash tools/install-toolchain.sh
export PATH="$HOME/.local/share/godot-template/toolchain/bin:$PATH"
```

No OpenBot, o diretório de ferramentas fica no volume persistente `/data`.

```bash
bash tools/install-toolchain.sh /data/OpenBot/Shared/toolchains/godot-template/toolchain /data/.local/bin
export PATH="/data/.local/bin:$PATH"
```

Os comandos ficam disponíveis em sessões dos agentes cujo `PATH` inclui `/data/.local/bin`. Para um shell não interativo com ambiente restrito, execute o `export` no próprio comando. Para provisionar de novo a partir do terminal Unraid, use `docker ps --format '{{.Names}} {{.Image}}'`, identifique o container OpenBot e execute `docker exec -it --user 99:100 NOME_DO_CONTAINER bash`. Dentro do container, vá ao diretório de trabalho e rode o bloco do OpenBot como o usuário do serviço.

Em outros sistemas, instale [Godot 4.7-stable](https://github.com/godotengine/godot/releases/tag/4.7-stable) e use `python -m pip install -r requirements-dev.txt` em um ambiente virtual. A validação completa e a CI usam Linux.

## Validação

```bash
godot --version
python3 tools/validate.py
git diff --check
```

O validador verifica lint e formatação, importa uma cópia de trabalho, inicializa a cena principal e testa o autoload `Network` com um servidor e dois clientes Godot em processos separados. A troca de dados verificada é a replicação da lista de jogadores pelas RPCs existentes. Os logs separados registram entrada, replicação, saída voluntária de um cliente e limpeza do outro cliente após o encerramento do servidor. Use `--log-dir CAMINHO_NOVO` para escolher o diretório de evidências. A CI usa o mesmo comando e publica os arquivos.

A importação com cache vazio pode registrar erros da fonte Kurland enquanto o recurso ainda é gerado. O validador tolera apenas essas mensagens na primeira importação e exige ausência de erros na segunda e nas execuções. Use `bash run_headless_server.sh` para um servidor manual. Em mudanças de gameplay em rede, complete com um teste com pelo menos dois jogadores e chegue a quatro quando a mudança afetar lotação ou sincronização.
