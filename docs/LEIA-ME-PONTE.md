# Ponte de comandos entre o DSH e o Windows

Esta ponte deixa o agente executar comandos no Windows sem você copiar e colar.
Ela usa a pasta que a `dsh-ponte` já compartilha:

```text
container: /root/Ambiente/entregas
Windows:   C:\Users\<seu-usuario>\DSH
```

## Como funciona

1. O agente grava um `.ps1` em `comandos\`.
2. A tarefa **DSH - vigia Windows** executa o arquivo como administrador.
3. A saída vira `resultados\<id>.json`.
4. O agente lê o resultado e continua.

O vigia roda no logon, escondido, com privilégio máximo. Ele fica em
`C:\Users\<seu-usuario>\DSH\dsh-watch.ps1`.

## Instalação

1. No PowerShell, ligue a ponte:

```powershell
podman start dsh-ponte
```

2. Espere alguns segundos e confira:

```powershell
dir C:\Users\<seu-usuario>\DSH
```

Precisam aparecer `dsh-watch.ps1`, `instalar-vigia.bat` e `instalar-vigia.ps1`.

3. Clique com o botão direito em `instalar-vigia.bat` e escolha
   **Executar como administrador**. Aceite o aviso do Windows.

O instalador cria a tarefa **DSH - vigia Windows**, inicia o vigia e mostra o
estado. O log fica em `C:\Users\<seu-usuario>\DSH\dsh-watch.log`.

## Como testar

Peça ao agente para rodar um comando simples. Ele usa o `win-exec` no container
e devolve a saída do Windows. Um bom primeiro teste é `whoami` e `Get-Date`.

## Como desligar

Clique com o botão direito em `desinstalar-vigia.bat` e escolha
**Executar como administrador**. Ele cria o `parar-vigia.txt`, para o vigia e
remove a tarefa do logon.

Para parar só nesta sessão, crie o arquivo:

```text
C:\Users\<seu-usuario>\DSH\parar-vigia.txt
```

O próximo logon não inicia de novo se a tarefa tiver sido removida.

## Segurança

Enquanto o vigia estiver ativo, o agente pode executar qualquer comando no
Windows com privilégio de administrador. Ele não pede confirmação a cada
comando. O log registra o que foi executado.

Se quiser reduzir o risco, use o `desinstalar-vigia.bat` quando não estiver
usando o agente para tarefas do Windows, ou edite a tarefa para `RunLevel
Limited` no Agendador de Tarefas.

## Se não funcionar

```powershell
podman ps -a --filter name=dsh-ponte
schtasks /query /tn "DSH - vigia Windows" /v /fo LIST
type C:\Users\<seu-usuario>\DSH\dsh-watch.log
```

O primeiro comando mostra se a ponte está rodando. O segundo, se a tarefa
existe. O terceiro, o que o vigia fez.

Se a pasta `comandos` estiver vazia, o agente ainda não enviou nada. Se o
`resultados` não aparecer, veja o log e confira se o `dsh-ponte` está de pé.
