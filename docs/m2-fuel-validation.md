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
