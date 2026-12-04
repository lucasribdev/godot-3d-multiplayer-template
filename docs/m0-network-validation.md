# Validação da rede do veículo M0

No Linux, execute `python3 tools/validate.py` com a ferramenta fixada no repositório. O comando importa o projeto em uma cópia isolada, testa as três travessias, executa a regressão ENet e valida assentos e condução remota. Os logs ficam no diretório exibido na primeira linha. A arena é usada para reproduzir as condições da M0.

## Roteiro Windows com duas máquinas

1. Nas duas máquinas, abra a mesma revisão no Godot indicado em `tools/godot-version` e aguarde a importação. Selecione **Forward+** no editor, registre o renderizador em cada máquina e execute `scenes/level/level.tscn` com F6. Se Forward+ não inicializar, guarde o erro do editor e identifique separadamente qualquer execução em Compatibility.
2. Na primeira máquina, hospede a sessão jogável. Na segunda, conecte duas instâncias ao IPv4 da primeira. Use uma LAN com UDP 8080 acessível no host. Mantenha três jogadores registrados, contando o host, e reserve a quarta vaga para a entrada tardia.
3. Caminhem até o veículo no centro da arena. Use 1 para condutor, 2–4 para passageiros e F para sair. Deixe um cliente no banco do condutor e confirme a ocupação nas duas máquinas.
4. No condutor remoto, dirija com W/S, A/D e Espaço. Confira a posição do veículo nas duas máquinas e a câmera do condutor e dos passageiros. Alterne a perspectiva com V. Depois que o carro sair da posição inicial, conecte a quarta instância e confira se ela já vê a pose atual e os bancos ocupados. Tente conectar uma quinta instância e confirme que ela não entra e que continuam quatro jogadores registrados.
5. Estacione. Com o veículo parado, solicite troca com o número do banco desejado e confirme no outro jogador com G. Verifique que o novo condutor dirige, que F restaura o controle a pé e que uma saída bloqueada mantém o jogador sentado.
6. Com o condutor remoto acelerando, encerre sua instância. No host, confira que a tração termina, que a frenagem inicia e que, após o carro parar e a sessão reconhecer a saída, outro jogador consegue assumir e dirigir.
7. Repita a condução com o emulador de rede da equipe configurado para UDP com 50 ms de atraso em cada sentido e perda de 2%. Registre RTT e perda observados, versões, papel de cada janela, resposta ao freio, correções visuais e preservação da câmera.

Os testes headless injetam também comandos com remetente, geração, sequência, passo e valores inválidos, uma interrupção contínua do fluxo de comandos, um obstáculo deslocado no trajeto de desembarque e duas solicitações de saída no mesmo passo. A recuperação de queda usa posições medidas na arena. O cliente interpola o chassi, e o host é a única instância que simula rodas e suspensão.
