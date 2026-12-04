# Prova do tanque e da perda de tração

1. Abra `scenes/tests/m2_fuel_yard.tscn` com F6 no Godot 4.7-stable. Hospede uma sessão local. O HUD mostra 0,36 L de 0,50 L e o bloqueio de tração enquanto R1 estiver vazio.
2. Junto ao carro laranja, pegue a roda com cubo azul usando R. Aproxime-se do encaixe dianteiro direito e use R com o carro parado. O bloqueio de R1 deve desaparecer.
3. Junto ao banco do condutor, pressione 1 para entrar. Use W para avançar, solte o acelerador e freie com Espaço. Após parar, use S para engatar a ré. Confira a queda do nível em frente e em ré. O nível fica estável com o acelerador solto ou o freio aplicado.
4. Em uma área livre da arena, repita a aceleração até o HUD indicar **Tanque vazio** e **Sem tração**. O carro deixa de acelerar, continua no embalo e ainda para com Espaço. Com o carro parado, saia com F e retire a roda com R. O HUD deve mostrar **Tanque vazio** e atribuir o bloqueio ao R1.
5. Volte ao menu e hospede outra sessão. O nível inicial retorna a 0,36 L. Para repetir com tanque cheio ou vazio, ajuste `Initial Liters` no nó `Environment/Vehicle/FuelTank` da cena antes de executá-la novamente.

O nó opcional `FuelTank` define a capacidade, o nível inicial e a taxa em litros por segundo sob carga total. O veículo do host desconta a fração da força disponível na direção comandada, depois das regras de tração e freio e quando uma roda motriz toca o piso. Frente e ré a cargas relativas iguais consomem a mesma quantidade. No passo que zera o nível, a força do motor é cortada. A precedência do freio de R1 continua valendo. O tanque retorna ao nível inicial na troca de sessão e conserva o nível quando o carro é reposicionado na mesma sessão.

A interface da próxima etapa é `FuelTank.accept_fuel(offered_liters)`. O host recebe uma oferta positiva finita, limita o crédito ao espaço disponível e devolve os litros aceitos para o chamador descontar da origem. O HUD lê o estado local do host. A replicação do tanque e a interação de abastecimento são etapas posteriores.

```bash
godot --headless --import
godot --headless --fixed-fps 60 res://tests/headless/m2_fuel.tscn
python3 tools/validate.py
```

A prova automatizada usa o host jogável, ações de entrada simuladas e o mesmo veículo da cena. São 36 passos a 55% em cada direção, com 0,0396 L esperados por trecho. A prova confere deslocamento, repouso, embalo, freio com e sem acelerador, limites do tanque e da transferência, retomada após transferência direta, corte de força a zero, frenagem física, precedência de R1 e texto do HUD. O validador executa a prova com limite de 25 segundos e preserva as regressões M0 e M1. A disposição gráfica do HUD, o teclado humano e o Forward+ ficam para o roteiro manual.

## Galão e abastecimento manual

1. Abra a mesma cena M2 com F6 no Godot 4.7-stable e hospede. O galão vermelho começa com 0,30 L. O tanque começa com 0,36 L dos 0,50 L disponíveis.
2. Perto do galão, use C para pegá-lo. Ande alguns passos e confira se o galão acompanha a mão. Pressione V para checar a visibilidade em primeira pessoa. Use X em um local livre para soltar e C para recolher. Tente pegar a roda com o galão na mão e depois tente pegar o galão com a roda na mão. O aviso deve pedir a liberação da mão nos dois casos.
3. Com o galão na mão, use B longe do carro. Depois aproxime-se do marcador **Bocal · B** na traseira e use B novamente, com o carro parado e a pé. O tanque fica cheio e o galão fica com 0,16 L. Use B outra vez e confirme que o aviso de tanque cheio mantém ambos os volumes.
4. Para repetir com tanque vazio, ajuste `Initial Liters` do tanque para 0 no Inspetor antes de executar a cena. Deixe R1 vazio, abasteça e tente dirigir. R1 ainda bloqueia a tração. Depois de instalar a roda usando R, o carro pode dirigir. O galão vazio permanece carregável, e B informa que está vazio.
5. Para revisar a legibilidade no Forward+, repita com o nível inicial de 0,004 L e R1 vazio. O painel deve mostrar **< 0,01 / 0,50 L** junto ao motivo **R1 vazio**. Com zero exato, mostra **0,00 / 0,50 L** e **Tanque vazio** junto ao motivo de R1.

```bash
godot --headless --fixed-fps 60 res://tests/headless/m2_fuel_can.tscn
```

A prova headless hospeda a cena M2 e simula C, R, X, B e a entrada no assento. Verifica identidade, colisão no chão, acompanhamento da mão, exclusão roda/galão, recusas, transferência parcial, conservação com tolerância de 0,000001 L, oferta sem efeito pela precisão e retomada com R1. A conferência visual e o teclado humano são passos manuais. A interação do galão e o HUD funcionam no host jogável. O galão, seu volume e a recuperação de um portador remoto serão tratados na #17.
