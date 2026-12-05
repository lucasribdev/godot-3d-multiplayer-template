# Sobrevivente do RoadTrip

Modelo e animações originais do RoadTrip, criados pelo OpenBot 3D Artist no Blender. A roupa combina camisa de lona com mangas dobradas, calça cargo, botinas e boné. O conjunto segue a licença [MIT do repositório](../../../LICENSE).

- `roadtrip_humano.blend` é a fonte editável. As sete ações ficam no editor Action Editor. A paleta está empacotada no arquivo.
- `roadtrip_humano.glb` contém um esqueleto de 20 ossos e 2.380 triângulos. Corpo, cabeça e braços usam o mesmo material fosco e uma paleta de 64 × 64 pixels. O Godot extrai a paleta incorporada para o PNG ao lado do GLB.
- Na importação, a altura é 1,727 m, a frente é +Z, a escala é 1 e a origem fica entre as solas, em Y = 0. A malha é compatível com a cápsula existente de 1,73092 m de altura.

## Clipes

| Clipe | Uso |
| --- | --- |
| `Idle` | Ciclo parado |
| `Walk`, `Run` | Ciclos de caminhada e corrida no lugar |
| `Jump`, `Fall` | Impulso e queda sem deslocamento do nó raiz |
| `SitDriver`, `SitPassenger` | Ciclos de cabine com mãos no volante ou sobre as pernas |

O movimento vem do controlador existente. A cena do RoadTrip mapeia os estados de caminhada e corrida para `Walk` e `Run`, com referências de passada de 1,55 e 3,6 m/s. Os dois clipes tocam em sentido inverso para o pé apoiado passar para trás em relação ao corpo. A reprodução acompanha os 3,0 e 4,75 m/s do controlador. `Jump` e `Fall` tocam uma vez. O assento confirmado seleciona `SitDriver` ou `SitPassenger`.

## Encaixe no Godot

- Instancie o GLB sob o nó visual do RoadTrip, com transformação local identidade. A pose sentada já inclui a compensação vertical para a superfície do assento. No referencial do chassi, as quatro âncoras têm X ±0,44 m e Y 0,22 m. Z é 0,66 m na frente e −0,69 m atrás. A almofada termina em Y ≈0,355 m.
- `Eyes` está preso ao osso `head`. Em repouso corresponde aproximadamente a (0; 1,588; 0,093) m no espaço do modelo. É a origem visual da primeira pessoa a pé. A cabine usa a âncora de câmera do assento.
- `Grip_R` e `Grip_L` estão presos a `hand_R` e `hand_L` na importação. A roda e o galão seguem a posição de `Grip_R` enquanto carregados. O host calcula a soltura a partir da posição e da orientação do personagem.
- Em primeira pessoa local, oculte `RoadTrip_Cabeca` e `RoadTrip_Corpo` e mantenha `RoadTrip_Bracos` visível. Em terceira pessoa e para os outros jogadores, mostre as três malhas. A integração do controlador, da rede e dos itens fica na etapa de gameplay da #44.

As prévias de cabine usam a carroceria e as âncoras da cena RoadTrip em Godot 4.7. Quatro instâncias tocam os clipes sentados simultaneamente em um ensaio visual isolado. A prévia de primeira pessoa usa o enquadramento existente e aplica a visibilidade local descrita acima.
