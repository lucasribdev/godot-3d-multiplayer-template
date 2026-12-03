# Prova solo da roda modular

1. Abra `scenes/tests/m1_wheel_yard.tscn` no Godot 4.7-stable e pressione F6. Hospede uma sessão local na tela inicial.
2. Caminhe até o carro laranja no centro da arena. Procure a roda com cubo azul ao lado da dianteira direita. Chegue perto e pressione R. Confira que a mesma roda sai do chão e acompanha a mão direita.
3. Vá até a placa R1 na dianteira direita. Com o carro parado, pressione R para instalar. O cubo azul deve aparecer no encaixe e o carro fica liberado para dirigir.
4. Use 1 junto ao banco do condutor para entrar. Dirija com W/A/S/D, freie com Espaço e, após parar, saia com F. Volte ao encaixe R1 e pressione R para puxar a roda de volta para a mão.
5. Caminhe para uma área livre e use X para soltar. Recolha novamente com R. Use V para conferir a perspectiva em primeira pessoa e volte à terceira pessoa com V.
6. Tente pegar ou instalar fora de alcance e confira a mensagem na tela. As rejeições de peça incompatível e encaixe ocupado usam peças auxiliares no teste automatizado.

O encaixe vazio corta a tração e mantém o freio. A quarta suspensão continua ativa para sustentar o chassi durante a prova. Só o encaixe R1 recebe peças. As outras três rodas e a bateria são fixas. As transições exigem o carro parado e o jogador a pé. A rede de peças fica para a #11.

Após a importação, rode a validação isolada:

```sh
godot --headless --path . res://tests/headless/m1_wheel.tscn
```

No Linux, `python3 tools/validate.py` executa esse teste com prazo limite e roda a regressão da M0. O cenário usa a cena real da prova e eventos de teclado simulados para pegar, instalar, remover e soltar.
