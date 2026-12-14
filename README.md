# dsh-win-bridge

Ponte de comandos entre o DSH, que roda em um container Podman, e o Windows.
O container não tem acesso direto ao Windows. A ponte usa a pasta que a
`dsh-ponte` já compartilha e uma tarefa agendada no Windows.

## Como funciona

```text
agente no container
  -> /root/Ambiente/entregas/comandos/<id>.ps1
    -> dsh-ponte copia para C:\Users\<seu-usuario>\DSH\comandos
      -> dsh-watch.ps1 executa como administrador
        -> resultados/<id>.json
          -> dsh-ponte copia de volta
            -> win-exec entrega a saída ao agente
```

## Arquivos

| Arquivo | Onde roda | Para que serve |
|---|---|---|
| `windows/dsh-watch.ps1` | Windows | Vigia que executa os comandos e grava o resultado |
| `windows/instalar-vigia.ps1` | Windows | Cria e inicia a tarefa no logon |
| `windows/instalar-vigia.bat` | Windows | Atalho que pede administrador e chama o instalador |
| `windows/desinstalar-vigia.ps1` | Windows | Para o vigia e remove a tarefa |
| `windows/desinstalar-vigia.bat` | Windows | Atalho do desinstalador |
| `container/win-exec` | Container | Escreve o comando e espera o resultado |
| `docs/LEIA-ME-PONTE.md` | Windows | Guia para você |

## Instalação

1. Ligue a ponte de arquivos:

```powershell
podman start dsh-ponte
```

2. Copie os arquivos de `windows/` e `docs/LEIA-ME-PONTE.md` para
   `C:\Users\<seu-usuario>\DSH`.

3. Clique com o botão direito em `instalar-vigia.bat` e escolha
   **Executar como administrador**.

4. No container, o agente usa:

```bash
node /root/Ambiente/bin/win-exec /tmp/comando.ps1
```

## Segurança

O vigia roda com privilégio máximo e executa qualquer `.ps1` que o agente
colocar em `comandos`. Ele não pede confirmação por comando. O log fica em
`dsh-watch.log`.

Para desligar, rode `desinstalar-vigia.bat` como administrador. Para parar só
até o próximo logon, crie `parar-vigia.txt`.
