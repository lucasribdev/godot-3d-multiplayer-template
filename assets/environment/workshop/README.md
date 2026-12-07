# Oficina do RoadTrip

Texturas originais do RoadTrip, sob a licença [MIT do repositório](../../../LICENSE). Cada material triplanar pode ser aplicado a uma nova malha sem unwrap. O concreto, o reboco e a madeira são 256 × 256. O aço da garagem e a pintura da perua compartilham a textura de metal. A máscara de óleo e pneu é 512 × 512 e está limitada ao piso da garagem.

A caixa deriva de `SM_WoodenCrate_01`, um asset original do 3D Artist do projeto. `caixa_oficina.blend` é a variante editável. O GLB da variante mantém as medidas, a geometria e o pivô central na base. A oficina usa essa variante no lugar da instância original, que continua disponível nas outras cenas.

O Godot remapeia apenas `RoadTrip_Petroleo` para `metal_perua.tres` na importação da carroceria existente. A projeção usa o espaço local das peças para acompanhar o movimento da perua. Os GLBs da perua e das rodas continuam sendo os originais.
