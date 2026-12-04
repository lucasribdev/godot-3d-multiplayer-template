# Prova solo da roda modular

1. No Windows, abra o projeto no Godot 4.7-stable com o renderizador Forward+. Abra `scenes/tests/m1_wheel_yard.tscn`, pressione F6 e hospede uma sessão local.
2. Caminhe até o carro laranja no centro da arena. Procure a roda com cubo azul ao lado da dianteira direita. Chegue perto e pressione R. Confira que a mesma roda sai do chão e acompanha a mão direita.
3. Com a roda na mão, use V antes de instalar. Em primeira pessoa, olhe para a mão direita e confira a roda, a mira e os comandos no HUD. Vá até R1 e, com o carro parado, pressione R. Confira o cubo azul no encaixe, o HUD atualizado e que o carro pode dirigir. Use V para voltar à terceira pessoa.
4. Use 1 junto ao banco do condutor para entrar. Dirija com W/A/S/D, freie com Espaço e, após parar, saia com F. Volte ao encaixe R1 e pressione R para puxar a roda de volta para a mão.
5. Use V de novo após remover, com a roda ainda na mão. Confira a visibilidade, a mira e o HUD. Caminhe para uma área livre e use X para soltar em primeira pessoa. Recolha com R e volte à terceira pessoa com V.
6. Tente pegar ou instalar fora de alcance e confira a mensagem na tela. As rejeições de peça incompatível e encaixe ocupado usam peças auxiliares no teste automatizado.

O encaixe vazio corta a tração e mantém o freio. A quarta suspensão continua ativa para sustentar o chassi durante a prova. Só o encaixe R1 recebe peças. As outras três rodas e a bateria são fixas. As transições exigem o carro parado e o jogador a pé. A rede de peças fica para a #11.

## Comparação das duas rodas

Abra `scenes/tests/m1_wheel_comparison.tscn` com F6 e hospede. A roda Aderente tem cubo azul e a Lisa tem cubo e faixa laranja. Ambas encaixam em R1. Instale uma, entre no banco 1 e siga na direção original do carro até o piso cinza. Faça a curva à esquerda, atravesse a faixa clara e freie. Saia para o menu e hospede novamente para repetir a partida com a outra roda. Use a mesma sequência de controles e compare o deslocamento lateral na curva. A prova isolada aplica entradas idênticas nos mesmos passos de física e comprova que ambas terminam.

Após importar o projeto, execute os testes isolados.

```sh
godot --headless --path . res://tests/headless/m1_wheel.tscn
godot --headless --fixed-fps 60 --path . res://tests/headless/m1_wheel_comparison.tscn
```

A comparação acelera por 96 passos, vira por 70 e freia por 150, com 60 passos/s. As duas rodas cruzaram a faixa a 15,5 m e pararam. Em duas execuções Linux, a Aderente deslocou 5,640 m lateralmente durante a curva e a Lisa deslocou 4,801 m, diferença de 0,839 m. O cosseno do maior desvio da vertical ficou em 0,993 e 0,992, acima do limite 0,90.

No Linux, `python3 tools/validate.py` executa os dois testes com prazo limite e roda a regressão da M0. O teste de interação usa a cena real com teclado simulado e confirma V antes de instalar e depois de remover, R para instalar e X para soltar em primeira pessoa. O roteiro Windows serve para conferir teclado humano e visibilidade com a câmera movida manualmente.

As execuções em janela no OpenBot usaram OpenGL Compatibility. O ambiente não expôs a extensão Vulkan `VK_KHR_surface` necessária para Forward+, então esse renderizador fica pendente no Windows.
