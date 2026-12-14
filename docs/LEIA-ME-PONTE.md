# Ponte de comandos entre o DSH e o Windows

Esta ponte deixa o agente executar comandos no Windows sem você copiar e colar.
Ela usa a pasta que a `dsh-ponte` já compartilha:

```text
container: /root/Ambiente/entregas
Windows:   C:\Users\<seu-usuario>\DSH
```

## Como funciona

O vigia tem duas partes:

- **DSH - vigia usuario**: roda como você, sem privilégio de administrador, e
  executa `comandos\*.ps1`.
- **DSH - vigia admin**: roda elevado e só executa `comandos-admin\*.ps1` se
  houver uma aprovação sua registrada no chat.

1. O agente grava um `.ps1`.
2. No caso administrativo, o DSH mostra o pedido de aprovação no chat.
3. Se você aprovar, o vigia admin confere a aprovação e executa.
4. A saída vira `resultados\<id>.json`.
5. O agente lê o resultado e continua.

A aprovação vale para um pedido específico. Rejeição, expiração e falta de
aprovação vão para `rejeitados` e não executam nada.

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

O instalador cria as tarefas **DSH - vigia usuario** e **DSH - vigia admin**,
inicia as duas e mostra o estado. O log do vigia comum fica em
`C:\Users\<seu-usuario>\DSH\dsh-watch.log` e o do administrativo em
`dsh-watch-admin.log`.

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

O vigia admin só executa comando administrativo depois de uma aprovação sua no
chat. O agente não consegue aprovar sozinho: o registro vem do serviço de
aprovação do DSH. O log registra o pedido, a decisão e a saída.

O limite: o agente tem root no container e pode alterar o plugin ou a sessão.
A barreira impede comando administrativo sem o seu clique, mas não é uma
barreira criptográfica contra um agente comprometido.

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
