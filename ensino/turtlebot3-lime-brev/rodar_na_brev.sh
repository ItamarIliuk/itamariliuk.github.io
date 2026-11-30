#!/usr/bin/env bash
# TurtleBot3 Lime x Isaac Sim 6.2 numa instancia NVIDIA Brev (Ubuntu 22.04) - receita LABRIOT/UTFPR-PG.
# Verificada em 30/11/2026 numa hyperstack_L40 (driver 570): 20/20 checks PASS em ~1h05.
#
# Uso, DENTRO da instancia (depois de "brev shell <nome>" ou "ssh <nome>"):
#   bash rodar_na_brev.sh            # instala tudo e roda todos os tutoriais (sem janela, gravando video)
#   bash rodar_na_brev.sh 06 13      # so alguns tutoriais (a instalacao e pulada se ja foi feita)
#
# Precisa de Dockerfile.isaac24 na mesma pasta que este script.
set -euo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE=/ephemeral/lime                      # disco grande da Brev; troque se a sua maquina nao tiver /ephemeral
[ -d /ephemeral ] || BASE="$HOME/lime"
REPO="$BASE/repo"
sudo mkdir -p "$BASE" && sudo chown "$(id -u):$(id -g)" "$BASE"
mkdir -p "$BASE/logs"
cd "$BASE"

# 1. Repositorio
[ -d "$REPO" ] || git clone https://github.com/ItamarIliuk/turtlebot3-lime-isaac-sim.git "$REPO"

# 2. Imagem Ubuntu 24.04 para o Isaac Sim (a Brev entrega 22.04; a ROS 2 Jazzy do Isaac Sim pede 24.04)
docker image inspect isaac24 >/dev/null 2>&1 || \
  docker build --build-arg UID="$(id -u)" --build-arg GID="$(id -g)" -t isaac24 -f "$AQUI/Dockerfile.isaac24" "$AQUI"

# 3. Conteiner do Isaac Sim: mesma rede do host (DDS), mesmo caminho do repositorio e o socket do Docker,
#    para que tools/run_all_checks.sh consiga ligar o conteiner ROS ao lado.
if ! docker ps --format '{{.Names}}' | grep -qx isaac; then
  docker rm -f isaac >/dev/null 2>&1 || true
  docker run -d --name isaac --gpus all --network host --ipc host \
    --user "$(id -u):$(id -g)" --group-add "$(stat -c %g /var/run/docker.sock)" \
    -e HOME="$BASE/home" -v /var/run/docker.sock:/var/run/docker.sock -v "$BASE:$BASE" \
    -w "$REPO" isaac24 sleep infinity
  mkdir -p "$BASE/home"
fi

# 4. Isaac Sim 6.2 (pip, ~24 GB) no conteiner  +  imagem ROS 2 Jazzy no host, em paralelo (~25 min ao todo)
if [ ! -x "$REPO/.venv/bin/python" ] || ! docker exec isaac test -f "$REPO/.venv/bin/isaacsim"; then
  echo "[receita] instalando Isaac Sim 6.2 (log: $BASE/logs/setup_isaacsim.log)"
  docker exec isaac ./scripts/setup_isaacsim.sh > "$BASE/logs/setup_isaacsim.log" 2>&1 &
  PID_ISAAC=$!
fi
echo "[receita] construindo a imagem ROS 2 Jazzy (log: $BASE/logs/ros_build.log)"
(cd "$REPO" && ./docker/run_ros.sh true) > "$BASE/logs/ros_build.log" 2>&1
[ -n "${PID_ISAAC:-}" ] && wait "$PID_ISAAC"

# 5. Compilar o workspace ROS 2 - OBRIGATORIO antes dos tutoriais 10 a 16
#    (sem isso: "Package 'lime_yolo' not found" e o tutorial 10 da 0/4 objetos)
(cd "$REPO" && ./scripts/build_ws.sh) > "$BASE/logs/build_ws.log" 2>&1
echo "[receita] workspace ROS 2 compilado"

# 6. Rodar os tutoriais sem janela, com checagem PASS/FAIL e gravacao dos videos em docs/assets/
echo "[receita] rodando os tutoriais (log: $BASE/logs/all_checks.log) - acompanhe com: tail -f $BASE/logs/all_checks.log"
docker exec isaac bash -c "RECORD=1 tools/run_all_checks.sh $*" 2>&1 | tee "$BASE/logs/all_checks.log" | grep --line-buffered -E "\]\[test\]|PASS|FAIL" || true   # um FAIL nao impede de empacotar os resultados

# 7. Empacotar os resultados para baixar
(cd "$REPO" && tar czf "$BASE/resultados.tgz" docs/assets/video docs/assets/img _out/checks ../logs 2>/dev/null)
echo
echo "[receita] pronto. Baixe no seu computador com:"
echo "  scp <nome-da-instancia>:$BASE/resultados.tgz ."
echo "e depois APAGUE a instancia:  brev delete <nome>  &&  brev ls"
