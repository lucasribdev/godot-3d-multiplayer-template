# Primeira viagem da garagem ao marco

1. Execute o projeto com F5 no Godot 4.7-stable. Use **Hospedar** para jogar solo ou abrir uma partida. Os clientes usam **Entrar** com o endereço do anfitrião e, quando necessário, `:porta`. O anfitrião continua ouvindo UDP 8080.
2. Hospede. O painel de ação à esquerda mostra o que está ao alcance. A pé, use Shift para correr e Espaço para dar um salto baixo. Na garagem, pegue o mapa de papel na bancada com R para liberar M para o grupo. Pegue a roda com R, aproxime-se do encaixe dianteiro direito e pressione R de novo. Use 1 junto ao banco do condutor. Os assentos de passageiros usam 2–4. Siga na direção da placa **POSTO**. W acelera, A/D viram, Espaço freia e F permite sair quando o carro para.
3. O posto é o prédio azul-petróleo com cobertura âmbar. O galão está na área marcada sob a cobertura. Use a vaga marcada para manobrar ou parar. R recolhe o galão e, com ele na mão, R transfere combustível junto ao bocal do veículo enquanto estiver a pé e com o carro parado. O tanque começa baixo. Para trocar a roda, solte primeiro o galão com X. Use R para retirar R1, X para soltá-la, R para pegar uma das rodas do posto e R junto ao encaixe para montar. A aderente tem mais aderência que a lisa.
4. Depois do posto, siga pela faixa escura marcada **ASFALTO** para a volta mais longa ou pela saída **TERRA** para o trecho curto. Com a roda Lisa, o carro perde capacidade de acelerar na terra e a recupera gradualmente junto à borda. Um passageiro pode consultar o mapa com M e orientar enquanto o condutor mantém o controle. As rotas se encontram antes do **MARCO FINAL**. Passe sob o pórtico e pare na área pavimentada, com o condutor a bordo, R1 montada e o abastecimento feito.
5. Todos os jogadores conectados precisam estar embarcados ou a pé na área de chegada. Essa área vai de 0 a 11 m depois do marco, até 4,8 m para cada lado e até 2 m de altura. Se alguém estiver fora, o jogo mostra **Aguardando o grupo**. A partida conclui quando a pessoa se aproxima, embarca ou desconecta, desde que as demais condições continuem válidas. Todos veem o mesmo tempo de viagem e a roda instalada. A quantidade de combustível aparece apenas para quem está embarcado.
6. Para encerrar a sessão, pressione Esc e escolha **Voltar ao menu**. A tela de **Hospedar** e **Entrar** reaparece. Se o anfitrião encerrar a sessão, os clientes também retornam a esse menu. Se faltar combustível e o galão estiver fora de alcance, o anfitrião pode usar esse mesmo menu para recomeçar.


## Porta-malas

A pé, aproxime-se da traseira da perua parada. A tampa abre e os dois espaços
indicam a ocupação. Use H para guardar a roda ou o galão da mão. Com a mão
livre, use H para retirar o objeto. Se os dois espaços estiverem ocupados,
aproxime-se do lado do objeto desejado. R continua servindo para a roda
dianteira e para abastecer no bocal. Enquanto estiver com roda ou galão na
mão, o acesso ao banco do condutor e a troca para esse banco ficam indisponíveis.

## Medidas e pontos de integração

O projeto aparece como RoadTrip e continua usando o diretório de dados de
`3D Multiplayer Template` para manter `user://`, incluindo logs e cache local.
O caminho usa `godot/app_userdata` no Linux e `Godot/app_userdata` no Windows e
macOS, sob a pasta de dados de cada plataforma. Os presets de exportação locais
continuam sendo usados normalmente. [Caminhos de dados do Godot](https://docs.godotengine.org/en/stable/tutorials/io/data_paths.html)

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
prova cooperativa usa host jogável e cliente ENet locais. O cliente instala a
roda, abastece e consulta o mapa durante a condução do host. Um terceiro processo
entra depois e também recebe o resultado. A regressão de quatro assentos cobre
disputa pela roda e desembarques na vaga do posto. Outra prova usa um servidor
dedicado e três clientes para verificar aviso, retorno a pé, desconexão e
resultado compartilhado. A recuperação de roda e galão também roda em ENet.

## Medição da bifurcação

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
