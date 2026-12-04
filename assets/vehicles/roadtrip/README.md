# Perua RoadTrip

Modelos originais produzidos para o RoadTrip, sem conteúdo de terceiros.
Aplica-se a licença MIT do [repositório](../../../LICENSE).

- `roadtrip_perua.blend` é a fonte editável, com coleções independentes para carroceria e roda.
- `roadtrip_carroceria.glb` contém a carroceria, quatro assentos, os centros das rodas e a referência `Bocal`.
- `roadtrip_roda.glb` contém uma roda visual com pivô no centro do cubo e eixo de rotação X. O pneu mede 0,78 m de diâmetro por 0,32 m de largura.

No Godot, a frente é +Z e a escala é em metros. Instancie a carroceria com
transformação local identidade na raiz do `VehicleBody3D` existente. Os nós
`Assento_*`, `Cubo_*` e `Bocal` são referências visuais para alinhamento.
A roda dianteira direita começa ausente no cenário de montagem.
Seu centro fica no `Cubo_R1`, em `(-0.87, 0.04, 1.12)`.

A carroceria tem 2.356 triângulos e cada roda tem 532. A perua com quatro rodas
soma 4.484 triângulos, usa três materiais e não usa texturas.
