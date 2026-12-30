# dsh-win-bridge

Ponte entre o DSH, que roda em um container Podman, e o Windows. Há dois canais:

1. **SSH direto (`win-ssh`)**: comandos comuns, builds, testes e consultas.
   Saída ao vivo, vários ao mesmo tempo, tempo pedido respeitado e cancelamento.
   Roda numa sessão SSH, fora da tela do usuário.
2. **Vigia pela pasta espelhada (`win-exec` + `dsh-watch.ps1`)**: tela, janela,
   instalação com interface e reserva quando o SSH não está disponível. Roda na
   sessão em que o usuário está logado, como administrador.

## Como funciona o SSH

```text
agente no container
  -> win-ssh sobe o script por scp para C:\Users\<seu-usuario>\DSH-trabalho\jobs
    -> ssh executa bootstrap.ps1 (grava PID e horário em jobs\<id>.json)
      -> powershell filho herda o console: a saída volta ao vivo pelo SSH
    -> win-ssh --cancel <id> roda cancelar.ps1 (confere PID e horário, mata a árvore)
```

Configuração do `win-ssh` fica fora do repositório, num arquivo local do
container (`~/.config/dsh-win/ponte.json`) com host, porta, usuário e caminho da
chave SSH. Variáveis `DSH_WIN_HOST`, `DSH_WIN_PORT`, `DSH_WIN_USER`, `DSH_WIN_KEY`
e `DSH_WIN_BASE` substituem os valores do arquivo.

Códigos de saída do `win-ssh`: `0` sucesso do script, `2` uso errado,
`126` bloqueado pela lista de comandos destrutivos, `124` tempo esgotado,
`130` cancelado, `255` falha de conexão SSH.

## Como funciona o vigia

```text
agente no container
  -> win-exec grava entregas/comandos/<id>.ps1 (cabeçalhos DSH-TIMEOUT e DSH-EXCLUSIVE)
    -> dsh-ponte copia para C:\Users\<seu-usuario>\DSH\comandos (rodada quente, ~0,5 s)
      -> dsh-watch.ps1 executa como administrador, até 4 ao mesmo tempo
        -> resultados/<id>.json (atômico, com cancelled e timeout)
          -> dsh-ponte copia de volta (rodada quente)
            -> win-exec entrega a saída ao agente
```

O vigia v4 não bloqueia num comando só: lê a saída de cada processo em paralelo,
respeita o tempo do cabeçalho `# DSH-TIMEOUT <segundos>` (padrão 600, sem corte
fixo), aceita cancelamento pelo arquivo `cancelar\<id>.txt` com `cancelar` ou
`timeout`, e registra os vivos em `DSH-trabalho\rodando\<id>.json` para, ao
reiniciar, interromper pelo PID conferido quem estava rodando em vez de repetir
o comando. O limite simultâneo fica em `dsh-watch.config.json`
(`maxSimultaneous`, padrão 4, de 1 a 16).

`win-exec` de uso comum:

```bash
node win-exec /tmp/comando.ps1              # tempo padrão 600 s
node win-exec /tmp/comando.ps1 120          # 120 s, com cancelamento ao fim
node win-exec /tmp/comando.ps1 120 --tela   # exclusivo: um por vez (testes de tela)
node win-exec --cancel <id>                 # para um comando em andamento
```

Sem SSH disponível, o cancelamento do `win-exec` cai para o arquivo na pasta
espelhada. O resultado ganha o campo `cancelled`: cancelamento por pedido sai
com `exit` 130 e `cancelled` verdadeiro; tempo esgotado sai com `exit` -1 e
`timeout` verdadeiro.

## A ponte de pastas

O `ponte/dsh-sync` copia nos dois sentidos entre `entregas` e a pasta do Windows.
A varredura completa roda a cada 5 s; as pastas de comando (`comandos`,
`cancelar`, `resultados`, `executados`) são conferidas à parte a cada 0,5 s
(`DSH_SYNC_HOT_EVERY`). A cópia é atômica (temporário `.dsh-tmp-` na pasta de
destino, renomeado no fim). Arquivo que existe dos dois lados com conteúdo
diferente nunca é sobrescrito. O guia completo está em `ponte/LEIA-ME.md`.

## Arquivos

| Arquivo | Onde roda | Para que serve |
|---|---|---|
| `windows/ssh/bootstrap.ps1` | Windows (sessão SSH) | Inicia o trabalho, grava PID e horário, aplica o tempo limite |
| `windows/ssh/cancelar.ps1` | Windows (sessão SSH) | Cancela pelo PID gravado, com horário conferido |
| `windows/dsh-watch.ps1` | Windows | Vigia v4: paralelo, exclusivo, cancelamento e recuperação |
| `windows/dsh-watch.config.example.json` | Windows | Exemplo de `dsh-watch.config.json` (limite simultâneo) |
| `windows/instalar-vigia.ps1` | Windows | Cria e inicia a tarefa `DSH - vigia Windows` no logon |
| `windows/instalar-vigia.bat` | Windows | Atalho que pede administrador e chama o instalador |
| `windows/desinstalar-vigia.ps1` | Windows | Para o vigia e remove a tarefa |
| `windows/desinstalar-vigia.bat` | Windows | Atalho do desinstalador |
| `container/win-ssh` | Container | Executa no Windows por SSH, com saída ao vivo e cancelamento |
| `container/win-exec` | Container | Escreve o comando na pasta e espera o resultado do vigia |
| `ponte/dsh-sync` | Container da ponte | Sincroniza as pastas nos dois sentidos, com rodada quente |
| `ponte/LEIA-ME.md` | Windows | Guia da ponte de pastas para você |
| `docs/LEIA-ME-PONTE.md` | Windows | Guia rápido da ponte de comandos |

## Instalação

1. Ligue a ponte de arquivos (comando completo no `ponte/LEIA-ME.md`, com
   `-e DSH_SYNC_HOT_EVERY=0.5`):

```powershell
podman start dsh-ponte
```

2. Copie os arquivos de `windows/` para `C:\Users\<seu-usuario>\DSH` e os dois
   scripts de `windows/ssh/` para `C:\Users\<seu-usuario>\DSH-trabalho\`
   (crie a pasta `jobs` dentro dela).

3. Clique com o botão direito em `instalar-vigia.bat` e escolha
   **Executar como administrador**.

4. No container, o agente usa:

```bash
node /root/Ambiente/bin/win-ssh /tmp/comando.ps1 120   # direto, com saída ao vivo
node /root/Ambiente/bin/win-exec /tmp/comando.ps1 --tela  # pela pasta, para tela
```

## Desempenho medido (30/12/2026, nesta máquina)

- `win-ssh` simples: mediana de ~1,2 s; três scripts de 5 s juntos em ~6,5 s.
- `win-exec` simples: mediana de 2,45 s (antes da rodada quente, 6 a 13 s).
- Vigia: um script curto termina com um de 20 s ainda rodando; rajada de 6
  comandos roda em lotes de 4 e 2, sem um travar os outros.

## Segurança

Os dois canais rodam com privilégio de administrador e executam qualquer `.ps1`
que o agente enviar, sem pedir confirmação por comando. A lista de bloqueio de
comandos destrutivos (formatar volume, apagar sombra, desligar a máquina e
afins) vale nos dois. Cancelamento só mata o processo pelo PID gravado, depois
de conferir o horário de início; nunca por nome. O log do vigia fica em
`dsh-watch.log` e o dos trabalhos SSH em `DSH-trabalho\ssh-jobs.log`.

Para desligar o vigia, rode `desinstalar-vigia.bat` como administrador. Para
parar só até o próximo logon, crie `parar-vigia.txt` na pasta `DSH`.
