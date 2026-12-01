Coletor de Logs Docker (coleta_logs_docker.sh)

Script em Bash desenvolvido para agilizar o diagnóstico de incidentes em ambientes baseados em Docker. Ele automatiza a coleta individual dos logs de todos os containers em execução ou parados no host, gera um retrato técnico completo da saúde do servidor e empacota tudo em um arquivo compactado pronto para transferência via scp.

🎯 Para que serve

Em cenários de falha ou instabilidade em produção, acessar container por container para extrair logs atrasa a resposta ao incidente. Esta ferramenta resolve esse problema ao:

Centralizar evidências: Reúne os logs de todos os serviços (aplicação, workers, filas, proxy, banco/cache) em uma única execução.

Facilitar o cruzamento de eventos: Grava todas as linhas com timestamp exato e captura tanto saídas padrão (stdout) quanto erros (stderr).

Contextualizar o incidente: Anexa automaticamente um diagnóstico de recursos do servidor (CPU, RAM, disco, reinicializações e falhas por falta de memória OOMKilled).

Agilizar o download: Entrega o pacote finalizado no /tmp com permissões seguras e exibe o comando scp pronto para uso.

⚙️ Como funciona (Resumo)

Ao ser executado, o script realiza quatro etapas sequenciais:

Descoberta Dinâmica e Snapshot: Identifica todos os containers existentes no host (docker ps -a) e cria o arquivo 00_snapshot_ambiente.txt contendo métricas de sistema (uptime, free -h, df -h), consumo dos containers (docker stats) e histórico de falhas/restarts (docker inspect).

Extração Individual de Logs: Para cada container encontrado, exporta os logs completos (ou filtrados por tempo) para um arquivo <nome_do_container>.txt isolado dentro de um diretório temporário.

Empacotamento e Segurança: Compacta os arquivos em .zip (utilizando .tar.gz automaticamente como fallback caso o utilitário zip não esteja instalado), ajusta a posse do arquivo para o usuário da sessão SSH e aplica permissão restrita (chmod 600).

Limpeza e Retenção: Remove o diretório temporário de trabalho e mantém apenas os 5 pacotes mais recentes em /tmp, evitando acúmulo desnecessário em disco.

🛠️ Pré-requisitos e Instalação (Antes do Uso)

Pré-requisitos

Sistema operacional Linux com Bash (4.0+).

Docker instalado e em execução.

Permissão de acesso ao daemon do Docker (usuário no grupo docker ou execução via sudo).

Utilitário zip (opcional — caso não esteja instalado, o script utiliza tar/gzip automaticamente).

Passo a passo de instalação no servidor

Baixe ou crie o arquivo do script no diretório de binários locais:

sudo nano /usr/local/bin/coleta_logs_docker.sh


(Cole o conteúdo do script coleta_logs_docker.sh, salve com Ctrl + O, pressione Enter e saia com Ctrl + X.)

Conceda permissão de execução ao script:

sudo chmod +x /usr/local/bin/coleta_logs_docker.sh


Valide se o comando está acessível no sistema:

coleta_logs_docker.sh --help


🚀 Como utilizar

1. Coleta completa (Padrão)

Extrai todo o histórico de logs disponível de todos os containers do servidor:

sudo coleta_logs_docker.sh


2. Coleta filtrada por janela de tempo (Opcional)

Para incidentes recentes ou ambientes com grande volume de logs, informe o intervalo desejado como parâmetro (aceita formatos nativos do Docker como 30m, 2h, 24h):

# Coleta apenas os logs das últimas 2 horas
sudo coleta_logs_docker.sh 2h

# Coleta apenas os logs dos últimos 30 minutos
sudo coleta_logs_docker.sh 30m


3. Transferência para sua máquina local (scp)

Ao finalizar, o script exibirá o tamanho do pacote gerado e o comando exato para download:

======================================================================
[+] Coleta concluída com sucesso!
    Arquivo gerado : /tmp/logs_docker_srv-_2026-12-01_16-30-00.zip (42M)
    Containers     : 15
    Retenção (/tmp): mantidos até 5 pacotes (removidos agora: 0)

Comando SCP para baixar na sua máquina:
  scp usuario@10.0.0.200:/tmp/logs_docker_srv-_2026-12-01_16-30-00.zip .
======================================================================


Basta copiar o comando exibido e executá-lo no terminal da sua máquina local.

Dica (Acesso via Jump Server / Bastion Host): Caso o servidor de aplicação esteja em uma rede privada acessível apenas através de um servidor de borda, adicione a flag -J ao comando scp:

scp -J usuario@IP_JUMP_SERVER usuario@10.0.0.200:/tmp/logs_docker_srv_2026-12-01_16-30-00.zip .


📦 Estrutura do pacote gerado

Ao descompactar o arquivo .zip (ou .tar.gz), os arquivos estarão organizados dentro de uma pasta única:

logs_docker_<hostname>_YYYY-MM-DD_HH-MM-SS/
├── 00_snapshot_ambiente.txt      # Diagnóstico de hardware, disco, RAM, status e OOMKilled
├── container-backend.txt         # Logs completos (stdout + stderr + timestamps)
├── container-worker.txt
├── container-redis.txt
└── ...
