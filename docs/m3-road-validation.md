# Primeira viagem da garagem ao marco

1. Abra o projeto com Godot 4.7-stable e escolha **ROAD TRIP** no menu. Para executar diretamente pelo editor, abra `scenes/level/first_road_trip.tscn` com F6. Em coop, abra **ROAD TRIP** em todas as instâncias antes de pressionar Host ou Join. Join aceita o endereço do host e, quando necessário, `:porta`. O host continua ouvindo UDP 8080.
2. Hospede. Na garagem, pegue a roda azul com R, aproxime-se do encaixe dianteiro direito e pressione R de novo. Use 1 junto ao banco do condutor. Os assentos de passageiros usam 2–4. Siga na direção da placa **POSTO**. W acelera, A/D viram, Espaço freia e F permite sair quando o carro para.
3. O posto é o prédio azul-petróleo com cobertura âmbar. O galão está na área marcada sob a cobertura. Use a vaga marcada para manobrar ou parar. C recolhe o galão e B transfere combustível junto ao bocal do veículo enquanto estiver a pé e com o carro parado. O tanque inicial da prova já permite completar as duas rotas.
4. Depois do posto, vire à direita na faixa escura marcada **ASFALTO** para a volta mais longa ou à esquerda em **TERRA** para o trecho curto. As rotas voltam a se encontrar antes do **MARCO FINAL**. Passe sob o pórtico e pare na área pavimentada. Repita com a outra saída.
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
| Recuperação | `VehicleSeats.recovery_origin` e `WheelYard.arena` apontam para `RoadTrip`. Os dois volumes usam X de −38 a 38 m, Z de −20 a 174 m e Y de −6 a 25 m. O veículo retorna à garagem e o galão procura posição livre a partir do posto seguindo as regras existentes. |

Os marcadores de chassi, roda e galão indicam as posições iniciais atuais. Ao trocar o veículo ou deslocar os recursos, ajuste os nós junto de seus marcadores. `Routes/Approach`, `Routes/Asphalt`, `Routes/Dirt` e `Routes/Arrival` guardam os eixos usados na prova automatizada.

## Provas automatizadas

```bash
godot --headless --import
godot --headless --fixed-fps 60 res://tests/headless/m3_road_routes.tscn
python3 tools/validate.py
```

A prova local usa o mesmo comando de condução do host, instala R1, percorre cada rota a partir da garagem e verifica estabilidade, parada e desembarque no marco. Raios físicos conferem piso contínuo, antigo obstáculo da arena desativado, garagem, bomba, divisor e limite oeste. O validador também abre a cena pelo menu em quatro processos ENet locais, usa Join com porta explícita, ocupa os quatro assentos e verifica os quatro desembarques no posto. Nesse teste a chegada do chassi ao posto usa a pose da vaga para isolar a verificação de espaço. O teste das duas rotas percorre a distância completa. Renderização Forward+, teclado humano e dois computadores físicos fazem parte do roteiro manual.
