# Bolinha de aprovação pendente para o Claude Code (Windows)

Uma bolinha flutuante no canto da tela com o número de pedidos esperando a sua resposta.

- **Clique:** abre a sessão do pedido mais antigo no app do Claude.
- **Mouse em cima:** mostra o projeto e o tipo de pedido.
- **Botão direito:** oculta.

## Instalação

Requer Windows e o app do Claude instalado. Baixe os arquivos, leia o código e rode na pasta:

```powershell
powershell -ExecutionPolicy Bypass -File .\instalar.ps1
```

O instalador copia o script para `%USERPROFILE%\.claude\hooks`, copia o ícone do app instalado e adiciona os hooks ao `settings.json` (com cópia em `settings.json.bak`).

## Remover

Apague de `%USERPROFILE%\.claude\settings.json` os hooks que citam `notificacao.ps1`.

## Limitações

- Depois de aprovar, a bolinha só some quando a ação termina.
- A detecção de recusa lê o registro da conversa e não foi testada.
- O link para a sessão usa arquivos internos do app, que podem mudar em atualizações.

Projeto pessoal, sem vínculo com a Anthropic.
