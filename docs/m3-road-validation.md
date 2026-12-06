# Primeira viagem da garagem ao repetidor

1. Execute o projeto com F5 no Godot 4.7-stable. Use **Hospedar** para jogar solo ou abrir uma partida. Os clientes usam **Entrar** com o endereço do anfitrião e, quando necessário, `:porta`. O anfitrião continua ouvindo UDP 8080.
2. Hospede. Ouça a transmissão da garagem e use N para repetir a mesma pista legendada. O painel de ação à esquerda mostra o que está ao alcance. A pé, use Shift para correr e Espaço para dar um salto baixo. Na garagem, pegue o mapa de papel na bancada com R para liberar M para o grupo. Pegue a roda Asfalto solta com R, aproxime-se do R1 dianteiro direito e pressione R de novo. As outras três já estão montadas. A perua só tem tração com os quatro encaixes ocupados. Use 1 junto ao banco do condutor. Os assentos de passageiros usam 2–4. Siga na direção da placa **POSTO**. W acelera, A/D viram, Espaço freia e F permite sair quando o carro para.
3. Pare na vaga sob a cobertura âmbar do posto. A pé, use R para pegar o galão sob a placa **GALÃO** e R de novo junto ao bocal da perua parada. A troca de rodas é opcional. Para trocar, libere a mão com X, retire com R a roda do encaixe escolhido e use X na área **RODAS RETIRADAS** para deixá-la acessível. Na fileira **RODAS · TODO TERRENO**, use R para pegar uma das quatro e instale-a com R no encaixe vazio. Saia com quatro Asfalto, quatro Todo Terreno ou uma mistura. Em dupla, uma pessoa pode abastecer enquanto a outra cuida das rodas.
4. Na bifurcação, **ASFALTO · CONTORNO** leva para a esquerda e **BARRO · SUBIDA** para a direita. Antes da subida há um recuo à direita, marcado **RECUO / RETORNO**, para frear, manobrar e voltar ao posto ou tentar de novo. Asfalto tem mais aderência no seco e Todo Terreno no barro. Com o papel recolhido, M mostra a garagem, o posto, o recuo e a caixa-d’água azul, que fica junto à chegada. Um passageiro pode consultar o mapa enquanto o condutor mantém o controle. Após a convergência, passe sob a placa **PÁTIO DO REPETIDOR** e pare na área pavimentada com quatro rodas montadas e o abastecimento feito.
5. Estacionar prepara a chegada. Pressione F para desembarcar e vá ao painel do repetidor, ao lado da caixa-d’água azul. Quando aparecer **R · Acionar repetidor**, pressione R. Os demais jogadores podem estar embarcados ou a pé no pátio, incluindo o caminho até o painel. Quem estiver fora mantém o aviso **Aguardando o grupo**. Quando essa pessoa retornar ou desconectar, o grupo pode acionar o painel. A primeira ativação válida exibe o resultado compartilhado e toca a última transmissão com legenda uma vez por jogador, inclusive para quem entrar depois. Combustível em litros aparece no resultado para quem estiver embarcado.
6. Para encerrar a sessão, pressione Esc e escolha **Voltar ao menu**. A tela de **Hospedar** e **Entrar** reaparece. Se o anfitrião encerrar a sessão, os clientes também retornam a esse menu. Se faltar combustível e o galão estiver fora de alcance, o anfitrião pode usar esse mesmo menu para recomeçar.


## Porta-malas

A pé, aproxime-se da traseira da perua parada. A tampa abre e indica a carga
dos espaços **1** e **2**. Cada espaço aceita uma roda Asfalto ou Todo
Terreno, um galão ou a bateria reserva. Use H para guardar o item da mão no espaço livre mais
próximo. Se os dois estiverem ocupados, o item fica na mão. Para retirar,
libere a mão, aproxime-se do lado do espaço desejado e confirme que o aviso
mostra o número correto antes de usar H.

O posto fornece 0,80 L ao todo, divididos entre o galão principal de 0,76 L e
o reserva de 0,04 L, sinalizado do outro lado da bomba. Use R com o galão
desejado na mão junto ao bocal. A roda ou o galão na mão impedem a entrada
e a troca para o banco do condutor. Itens no porta-malas acompanham a perua
inclusive se ela retornar à garagem após uma recuperação.

O validador cobre as quatro combinações em solo e em ENet. Em coop, host e
cliente guardam e retiram itens de lados diferentes, disputam o último espaço
e verificam que quem perdeu ainda tem o galão original. Um cliente tardio
confere a mesma carga depois do movimento e da recuperação.


## Bateria reserva

Antes de escolher a carga no posto, leia o quadro **BATERIA RESERVA** junto
à entrada da vaga. A pé, R mostra a pista por escrito. Os dois ramais passam
pela saída para a **Casa de manutenção** depois da junção. O desvio curto e
o pátio estão indicados no mapa de papel. A bateria está no piso, em frente
à casa. Use R para pegar, X para soltar e H para guardar atrás da perua parada.

Com dois espaços ocupados, H recusa a bateria e ela fica na mão. Solte-a com
X no pátio plano. Retire uma das cargas com H, deixe-a no piso e volte
para pegar e guardar a bateria. Pode retornar para recuperar o item deixado.
O mesmo ID segue no porta-malas até o pátio do repetidor. A conclusão pelo
rádio continua disponível nas condições atuais.

A prova solo dirige por ambos os ramais até o recuo da casa, testa a lotação
com dois galões e leva a bateria em espaços diferentes até o repetidor.
A prova ENet disputa a bateria, verifica lotação e reaproveitamento do item
deixado, troca o portador e confere a mesma carga em uma entrada tardia.

## Medidas e pontos de integração

O projeto aparece como RoadTrip e continua usando o diretório de dados de
`3D Multiplayer Template` para manter `user://`, incluindo logs e cache local.
O caminho usa `godot/app_userdata` no Linux e `Godot/app_userdata` no Windows e
macOS, sob a pasta de dados de cada plataforma. Os presets de exportação locais
continuam sendo usados normalmente. [Caminhos de dados do Godot](https://docs.godotengine.org/en/stable/tutorials/io/data_paths.html)

Use coordenadas locais de `Environment/RoadTrip`, com Y para cima e Z positivo saindo da garagem. A camada 2 contém o piso, as paredes e os obstáculos sólidos. A base de colisão é contínua. O asfalto contorna a encosta em piso plano. A faixa central de barro sobe fisicamente, e seu contorno também delimita a transição de aderência.

| Ponto | Posição ou medida |
| --- | --- |
| `Anchors/PlayerStart` | (−9, 0,10, −1). O círculo de entrada dos avatares tem raio de 3,4 m. |
| `Anchors/VehicleStart` | (0, 0,56, 0). A garagem tem pátio pavimentado de 28 × 24 m e cobertura com altura livre de 4,5 m. |
| `Anchors/WheelStart` | (−3,25, 0,43, 1,55). A roda atual está em `WheelYard/Parts/LooseWheel`. |
| `Anchors/StationParking` | (6,2, 0,56, 53,8), orientado para +Z. Largura livre de cerca de 6,7 m entre os postes. |
| `Anchors/FuelCanStart` | (8,9, 0,18, 55,7). O galão atual está em `WheelYard/FuelCan`. |
| Bocal funcional | `Environment/Vehicle/FuelFiller`, posição local (−0,88, 0,43, −0,98) no chassi atual. Alcance de 2 m. A bomba antiga é um obstáculo fixo do cenário. |
| Bifurcação e convergência | `Anchors/Fork` em Z = 66 m e `Anchors/Merge` em Z = 144 m. Asfalto com 8 m de largura e 96,3 m pelo eixo. Barro com 6,8 m de largura e 81,6 m pelo eixo, com ganho de 3 m de altura. |
| `Anchors/DirtTurnaround` | (−15,5; 0,035; 79,5). Recuo antes da subida, com 11,2 × 11 m de piso plano. |
| `Anchors/MaintenanceParking` | (5,7; 0,56; 152,3), área plana conectada à saída dos dois ramais. Bateria no piso em (12; 0,15; 151,25). |
| `Anchors/Finish` | (0; 0; 159,5). O pátio pavimentado tem 24 × 30 m. A zona de estacionamento vai até 11 m depois do pórtico e até 4,8 m para cada lado. |
| `Anchors/Repeater` | (−7,2; 0; 170), no armário com mastro ao fundo do pátio, ao lado da caixa-d’água azul. O painel fica na face dianteira do armário. A zona a pé inclui a passagem oeste até o painel. |
| `Station/RemovedWheelArea` | (13,65, 0, 56,9). Faixas pintadas para deixar as rodas removidas com X. As quatro Todo Terreno ficam na fileira em Z = 58,95 m, fora da vaga. |
| Recuperação | `VehicleSeats.recovery_origin` e `WheelYard.arena` apontam para `RoadTrip`. Os dois volumes usam X de −38 a 38 m, Z de −20 a 188 m e Y de −6 a 25 m. O veículo retorna à garagem e seus ocupantes desembarcam. A roda solta e o galão procuram espaço próximo dos respectivos pontos iniciais. |

A garagem reaproveita a caixa já atribuída em [assets/environment/ATTRIBUTIONS.md](../assets/environment/ATTRIBUTIONS.md). O painel da bomba do posto e as faixas do pórtico usam geometria original da cena. Os marcadores de chassi, roda e galão indicam as posições iniciais atuais. Ao trocar o veículo ou deslocar os recursos, ajuste os nós junto de seus marcadores. `Routes/Approach`, `Routes/Asphalt`, `Routes/Dirt` e `Routes/Arrival` guardam os eixos usados na prova automatizada.

## Provas automatizadas

```bash
godot --headless --import
godot --headless --fixed-fps 60 res://tests/headless/m3_road_routes.tscn
python3 tools/validate.py
```

A prova local vai da garagem à chegada pelas duas rotas com cada montagem
(quatro Asfalto, duas de cada ou quatro Todo Terreno). Ela recolhe o galão,
abastece, confirma o acesso aos quatro pneus e usa R/X para trocar e deixar
os pneus retirados na área pintada. A prova cooperativa usa host jogável e
cliente ENet locais. Os dois disputam o galão. O cliente abastece enquanto
o host instala uma Todo Terreno, e ambos conferem os quatro IDs montados
e o volume do tanque e do galão. O cliente consulta o mapa durante o caminho
e um terceiro processo recebe a montagem, a legenda final e o resultado
ao entrar depois.
As regressões também cobrem recuperação, interações bloqueadas por paredes,
porta-malas e desembarque de quatro ocupantes. A prova de chegada dedicada
mantém alguém fora do pátio, rejeita o acionamento nesse estado e confirma
que a desconexão libera o painel sem disparar o fim. Dois clientes a pé
disputam o acionamento e recebem o mesmo resultado. As seis travessias solo
confirmam que o motorista pode sair e concluir, e que estacionar, pedir
novamente ou pressionar N depois do resultado não repete o final.

## Tempos de referência da serra (#61)

Referência anterior ao acionamento do repetidor, que mede até o estacionamento.
Travessias solo a 60 passos de física por segundo com o mesmo controlador,
alvo de 5,1 m/s e 0,6737 L ao cruzar a bifurcação. O tempo posto–bifurcação
inclui abastecimento e as trocas executadas pela automação.

| Rota e montagem | Garagem–posto | Posto–bifurcação | Bifurcação–convergência | Convergência–pátio | Total | Combustível na chegada |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Asfalto, 4 Asfalto | 12,05 s | 4,85 s | 19,27 s | 5,03 s | 41,20 s | 0,401 L |
| Asfalto, mista | 12,05 s | 5,38 s | 19,23 s | 5,03 s | 41,70 s | 0,405 L |
| Asfalto, 4 Todo Terreno | 12,05 s | 5,92 s | 19,23 s | 5,03 s | 42,23 s | 0,406 L |
| Barro, 4 Asfalto | 12,05 s | 4,85 s | 15,45 s | 4,78 s | 37,13 s | 0,419 L |
| Barro, mista | 12,05 s | 5,38 s | 15,43 s | 4,82 s | 37,68 s | 0,424 L |
| Barro, 4 Todo Terreno | 12,05 s | 5,92 s | 15,42 s | 4,82 s | 38,20 s | 0,425 L |

Na subida o chassi chegou a Y = 3,38 m. No asfalto ficou abaixo de Y = 0,47 m.
A prova confere a aderência esperada de cada uma das quatro rodas em contato,
a parada e ré no recuo e os limites de recuperação do pátio estendido.

Para a primeira sessão humana, use Forward+, teclado e, em coop, duas
máquinas. Comece na garagem e siga o mapa de papel. No posto, abasteça e
compare as rotas primeiro com quatro Asfalto e depois com quatro Todo Terreno.
Experimente frear na subida e retornar ao recuo. Registre separadamente o tempo
até o posto, o tempo de abastecimento e troca, o ramal escolhido e a chegada.
Anote quando percebeu a caixa-d’água e se identificou a próxima curva pela
cabine. A sessão humana continua pendente. Os tempos acima são da automação.

## Medição histórica da bifurcação (#45)

Os números abaixo são da configuração anterior com troca exclusiva em R1.

Execute a cena de prova três vezes. Em cada execução, as quatro combinações
completam a viagem solo. As linhas `P1` registram o tempo de física entre os
planos da bifurcação (Z = 66 m) e da convergência (Z = 144 m) e o tempo total da
sessão até confirmar a chegada. O mesmo controlador aplica acelerador e direção
em todas as passagens, com alvo de 5,1 m/s e a mesma preparação no posto. Em cada
combinação, a entrada ocorreu com X e guinada zero, 4,996 m/s e 0,6737 L.

| Roda | Ramal | Mediana do trecho | Mediana da sessão |
| --- | --- | ---: | ---: |
| Aderente | Asfalto | 19,217 s | 41,333 s |
| Aderente | Terra | 16,233 s | 38,367 s |
| Lisa | Asfalto | 19,267 s | 41,400 s |
| Lisa | Terra | 24,900 s | 47,033 s |

Com a Aderente, a terra reduziu o tempo do trecho em 15,5% em relação ao asfalto.
Com a Lisa, o asfalto reduziu o tempo em 22,6% em relação à terra. A diferença da
Lisa se limita ao avanço dentro do polígono do ramal de terra, com transição
suave nos primeiros 2 m a partir da borda.

A sessão automatizada levou de 38 a 47 s de tempo simulado a 60 passos de física
por segundo, com posicionamento automatizado dos jogadores, sem deliberação e
sem procura de rota. O roteiro manual usa Forward+, controles reais e PCs
separados. Cronometre da primeira tentativa de montar R1 até a confirmação no
marco para avaliar a meta humana de 8 a 12 minutos da #26. Preferência de rota
e utilidade da orientação ficam para sessões com participantes.

## Quatro encaixes e contraste de piso (#59)

R1 é dianteiro direito, R2 dianteiro esquerdo, R3 traseiro direito e R4
traseiro esquerdo. Retire e recoloque cada roda com R e confirme que a perua
só volta a tracionar quando o último encaixe estiver ocupado.

A perua existente foi medida em piso plano, partindo parada com 0,80 L, a 60
passos de física por segundo. Aplicou-se 80% de acelerador por 82 passos e,
mantendo o acelerador, 90% de direção por outros 88. O trecho de barro foi
simulado na prova com a mesma classificação de contato usada pelo ramal de
terra, sobre o mesmo piso plano. A montagem mista usou Asfalto em R1/R4 e
Todo Terreno em R2/R3.

| Piso | Montagem | Rotação acumulada na curva | Deslocamento lateral absoluto |
| --- | --- | ---: | ---: |
| Seco | 4 Asfalto | 89,06° | 8,647 m |
| Seco | 4 Todo Terreno | 83,30° | 8,009 m |
| Seco | Mista | 85,01° | 8,252 m |
| Barro | 4 Asfalto | 61,85° | 5,875 m |
| Barro | 4 Todo Terreno | 89,67° | 8,732 m |
| Barro | Mista | 88,21° | 8,367 m |

Cada valor é a mediana de três repetições. A leitura de cada roda usa a sua
posição de contato e transita na borda do piso solto. A interpretação humana
fica pendente. No teste manual, peça ao condutor que descreva em qual montagem
a perua respondeu à mesma curva com mais facilidade e o que mudou entre os
pisos.
