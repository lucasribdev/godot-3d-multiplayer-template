# Primeira viagem da garagem ao marco

1. Abra o projeto com Godot 4.7-stable e escolha **ROAD TRIP** no menu. Para executar diretamente pelo editor, abra `scenes/level/first_road_trip.tscn` com F6. Em coop, abra **ROAD TRIP** em todas as instâncias antes de pressionar Host ou Join. Join aceita o endereço do host e, quando necessário, `:porta`. O host continua ouvindo UDP 8080.
2. Hospede. O aviso na parte inferior da tela mostra a ação ao alcance. A pé, use Shift para correr e Espaço para dar um salto baixo. Na garagem, pegue a roda da garagem com R, aproxime-se do encaixe dianteiro direito e pressione R de novo. Use 1 junto ao banco do condutor. Os assentos de passageiros usam 2–4. Siga na direção da placa **POSTO**. W acelera, A/D viram, Espaço freia e F permite sair quando o carro para.
3. O posto é o prédio azul-petróleo com cobertura âmbar. O galão está na área marcada sob a cobertura. Use a vaga marcada para manobrar ou parar. R recolhe o galão e, com ele na mão, R transfere combustível junto ao bocal do veículo enquanto estiver a pé e com o carro parado. O tanque começa baixo. Para trocar a roda, solte primeiro o galão com X. Use R para retirar R1, X para soltá-la, R para pegar uma das rodas do posto e R junto ao encaixe para montar. A aderente tem mais aderência que a lisa.
4. Depois do posto, siga pela faixa escura marcada **ASFALTO** para a volta mais longa ou pela saída **TERRA** para o trecho curto. Para o teste de navegação, siga o [roteiro da M4](m4-navigation-playtest.md). As rotas voltam a se encontrar antes do **MARCO FINAL**. Passe sob o pórtico e pare na área pavimentada. Todos veem “Viagem concluída” com o tempo desde o início da sessão, o combustível restante e a roda montada na chegada. Se faltar combustível e o galão estiver fora de alcance, o host pode voltar ao menu e abrir uma nova partida.
5. Para voltar à arena, saia para o menu da sessão e escolha **TEST ARENA**. A arena continua sendo a cena inicial do projeto.

## Medidas e pontos de integração

Use coordenadas locais de `Environment/RoadTrip`, com Y para cima e Z positivo saindo da garagem. A camada 2 contém o piso, as paredes e os obstáculos sólidos. A base de colisão é contínua e plana. As cores e marcações distinguem as superfícies nesta versão provisória.

| Ponto | Posição ou medida |
| --- | --- |
| `Anchors/PlayerStart` | (−9, 0,10, −1). O círculo de entrada dos avatares tem raio de 3,4 m. |
| `Anchors/VehicleStart` | (0, 0,56, 0). A garagem tem pátio pavimentado de 28 × 24 m e cobertura com altura livre de 4,5 m. |
| `Anchors/WheelStart` | (−3,25, 0,43, 1,55). A roda atual está em `WheelYard/Parts/LooseWheel`. |
| `Anchors/StationParking` | (6,2, 0,56, 53,8), orientado para +Z. Largura livre de cerca de 6,7 m entre os postes. |
| `Anchors/FuelCanStart` | (8,9, 0,18, 55,7). O galão atual está em `WheelYard/FuelCan`. |
| Bocal funcional | `Environment/Vehicle/FuelFiller`, posição local (−0,88, 0,43, −0,98) no chassi atual. Alcance de 2 m. A bomba antiga é um obstáculo fixo do cenário. |
| Bifurcação e convergência | `Anchors/Fork` em Z = 66 m e `Anchors/Merge` em Z = 144 m. Asfalto com 8 m de largura e 96,3 m pelo eixo. Terra com 6,8 m de largura e 81,3 m pelo eixo. |
| `Anchors/Finish` | (0, 0, 159,5). Pátio final de 22 × 22 m. |
| Recuperação | `VehicleSeats.recovery_origin` e `WheelYard.arena` apontam para `RoadTrip`. Os dois volumes usam X de −38 a 38 m, Z de −20 a 174 m e Y de −6 a 25 m. O veículo retorna à garagem e seus ocupantes desembarcam. A roda solta e o galão procuram espaço próximo dos respectivos pontos iniciais. |

A garagem reaproveita a caixa já atribuída em [assets/environment/ATTRIBUTIONS.md](../assets/environment/ATTRIBUTIONS.md). O painel da bomba do posto e as faixas do pórtico usam geometria original da cena. Os marcadores de chassi, roda e galão indicam as posições iniciais atuais. Ao trocar o veículo ou deslocar os recursos, ajuste os nós junto de seus marcadores. `Routes/Approach`, `Routes/Asphalt`, `Routes/Dirt` e `Routes/Arrival` guardam os eixos usados na prova automatizada.

## Provas automatizadas

```bash
godot --headless --import
godot --headless --fixed-fps 60 res://tests/headless/m3_road_routes.tscn
python3 tools/validate.py
```

A prova local monta R1, dirige até o posto, abastece, troca a roda e termina pelas
duas rotas com cada opção de roda. Também verifica o bloqueio de interações através
das paredes e a recuperação da perua, de um ocupante, de uma roda e do galão. A
prova cooperativa usa dois processos ENet locais. O cliente instala a roda e
abastece, o host dirige, e ambos recebem o resultado. A regressão separada com
quatro processos ocupa os quatro assentos e verifica os desembarques na vaga do
posto. O teste de quatro processos posiciona o carro na vaga para isolar o
desembarque.

O roteiro manual cobre renderização Forward+, controles reais e PCs separados.
Cronometre da primeira tentativa de montar R1 até a confirmação no marco para
comparar com a meta de 8 a 12 minutos.
