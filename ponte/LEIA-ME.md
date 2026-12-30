# Ponte entre o DSH e o Windows

O que faz: um container pequeno, separado do DSH, copia nos dois sentidos entre a
pasta `entregas` do DSH e uma pasta do Windows. Arquivo que só existe de um lado
é copiado para o outro. Arquivo que existe nos dois lados nunca é sobrescrito:
se o conteúdo for diferente, só aparece um aviso no log.

| Lado | Caminho |
|---|---|
| DSH | `/root/Ambiente/entregas` |
| Windows | `C:\Users\<seu usuário>\DSH` |

## Ligar a ponte

No PowerShell, cole este comando:

```powershell
podman rm -f dsh-ponte 2>$null
podman run -d --name dsh-ponte --restart unless-stopped `
  -v "$env:USERPROFILE\DSH:/win" `
  -v dsh-root:/dsh-root `
  -e DSH_SRC_DIR=/dsh-root/Ambiente/entregas `
  -e DSH_SYNC_DIR=/win `
  -e DSH_SYNC_EVERY=5 `
  -e DSH_SYNC_HOT_EVERY=0.5 `
  --entrypoint /dsh-root/Ambiente/ponte/dsh-sync `
  docker.io/smanx/deepseek-harness:latest
```

O primeiro comando apaga a versão anterior do container da ponte, se existir.
É seguro: os arquivos ficam nas pastas, não dentro do container.

Depois de ligar, abra a pasta `%USERPROFILE%\DSH` no Explorador. Em até um minuto
aparece o arquivo `PONTE-STATUS.txt`, que é o recibo de que a ponte está viva.

## Depois de mudar o script, recrie o container

Este é o detalhe que mais confunde. O Bash lê o script uma vez, na hora de
iniciar, e não relê o arquivo depois. Então:

- `podman restart dsh-ponte` **não** atualiza o script.
- `podman start dsh-ponte` **não** atualiza o script.
- Só `podman rm -f dsh-ponte` seguido do `podman run` completo carrega a
  versão nova.

Se o comportamento não mudou depois de uma alteração no `dsh-sync`, quase
certamente é porque o container continua rodando o texto antigo.

### Como saber qual versão está rodando

A versão atual imprime esta linha logo depois de `ponte ativa`:

```text
[sync] apagamentos: ligados (o apagado vai para a lixeira)
[sync] pastas rapidas (comandos cancelar resultados executados) a cada 0.5s; varredura completa a cada 5s
```

Se essa linha aparecer no log, a versão é a atual. Se o log for direto de
`ponte ativa` para as cópias, o container está com uma versão anterior.

Cuidado: `podman exec dsh-ponte cat .../dsh-sync` mostra o arquivo no disco, não
o que está rodando. As duas coisas podem ser diferentes, e é justamente esse o
caso quando a versão em execução está velha.

## Apagar arquivos

Apagar funciona nos dois sentidos. Se você apagar um arquivo na pasta do
Windows, ele some do DSH; se sumir do DSH, some da pasta do Windows.

O que é apagado não é destruído: vai para uma pasta `_apagados` dentro da pasta
do Windows, organizada por data e hora. Se apagar sem querer, é só pescar de lá.
A lixeira do lado do DSH fica em `/root/.ponte-lixeira`, dentro do volume.

Para desligar esse comportamento, adicione `-e DSH_SYNC_DELETE=0` no comando.
Aí a ponte só copia, nunca apaga.

## A memória da ponte

Para saber a diferença entre "arquivo apagado" e "arquivo novo", a ponte guarda
uma lista do que já viu dos dois lados, em `/root/.ponte-estado/conhecidos`,
dentro do volume `dsh-root`. Essa lista sobrevive a recriar o container.

Se essa pasta não existir ou estiver vazia, a ponte não tem memória e todo
arquivo apagado volta a ser copiado, porque para ela ele só existe de um lado.
Foi exatamente esse o bug de 06/12/2026.

Não apague essa pasta à mão. Na primeira rodada após recriar o container, a
ponte apenas registra o que já existe, sem apagar nada, e a memória se reconstrói
sozinha.

## Ver o que aconteceu

```powershell
podman logs -f dsh-ponte
```

As linhas que importam:

| Linha | Significado |
|---|---|
| `ponte ativa` | o container subiu e encontrou as duas pastas |
| `saida   arquivo` | foi do DSH para o Windows |
| `entrada arquivo` | veio do Windows para o DSH |
| `apagado arquivo` | sumiu de um lado e foi removido do outro, com cópia na lixeira |
| `ATENCAO:` | a trava de apagão em massa barrou a rodada |
| `existe dos dois lados com conteudo diferente` | conflito, as duas cópias foram mantidas |

O horário do log está em horário de Brasília.

## Desligar ou remover

```powershell
podman stop dsh-ponte      # para a cópia, sem apagar nada
podman start dsh-ponte     # religa (sem atualizar o script)
```

```powershell
podman rm -f dsh-ponte     # remove o container (os arquivos copiados ficam)
```

## Quando um arquivo não aparece do outro lado

Um comando por vez, no PowerShell:

```powershell
podman ps
podman logs --tail 20 dsh-ponte
podman start dsh-ponte
```

`podman ps` mostra se o container está de pé. O log mostra o que ele está
fazendo. Se o container não estiver na lista, o terceiro comando religa.

Se o arquivo estiver em `entregas` mas não chegar ao Windows, confira se o
destino montado é mesmo a sua pasta: `/win` precisa ser uma montagem real, e o
script espera em vez de gravar dentro do próprio container quando não é.

## Detalhes que valem saber

- A pasta do Windows é montada em `/win` dentro do container pequeno.
- A origem é `/root/Ambiente/entregas` do DSH, lida pelo volume `dsh-root`.
- A varredura completa roda a cada 5 segundos (`DSH_SYNC_EVERY`). As pastas de
  comando (`comandos`, `cancelar`, `resultados` e `executados`) são conferidas
  à parte a cada 0,5 segundo (`DSH_SYNC_HOT_EVERY`), então comando e resultado
  atravessam em menos de um segundo em vez de esperar a varredura inteira.
- A cópia é atômica: o arquivo é gravado num temporário `.dsh-tmp-` na pasta de
  destino e renomeado no fim, para o outro lado nunca ler um arquivo pela metade.
- O script recusa rodar se a pasta de destino estiver dentro da origem, e espera
  se a pasta do Windows não estiver montada de verdade.
- O container sobe sozinho ao reiniciar o Windows ou o Podman, por causa da
  opção `--restart unless-stopped`.

Para voltar ao ritmo antigo sem perder a cópia atômica, recria o container com
`-e DSH_SYNC_HOT_EVERY=5` no lugar de `0.5`. Aí as pastas de comando passam a
ser conferidas no mesmo ritmo da varredura completa.

## Travas de segurança nos apagamentos

- **Nunca apaga a pasta inteira de uma vez.** Se todos os arquivos iriam sumir,
  o script desconfia de falha de montagem e não apaga nada naquela rodada.
- **Nunca apaga um quinto ou mais de uma vez**, numa pasta com 20 arquivos ou
  mais. Isso cobre o caso da pasta do Windows aparecer vazia por falha.
- **A primeira rodada só registra o que existe**, então reinstalar nunca apaga.
- **O que é apagado vai para a lixeira**, nunca para o esquecimento.

Se um desses casos for proposital, reinicie o container com `-e DSH_SYNC_FORCE=1`
e a trava é ignorada naquela rodada.

## Enviando arquivos pelo chat

A skill `/dsh-ponte` faz esse caminho por você. Digite `/dsh-ponte` seguido do
pedido, em português comum:

- `/dsh-ponte as três planilhas de estudos`
- `/dsh-ponte o relatório de ontem`

Ela localiza os arquivos, copia para `entregas`, confere a cópia e ajusta a
permissão para o Windows conseguir abrir.

## Arquivos

- `dsh-sync`: o script que faz a cópia.
- `docker-compose.yml`: alternativa com compose, para quando formos montar a
  pasta do Windows direto no container do DSH.
- `scripts/dsh-sync`: cópia idêntica usada como referência.
