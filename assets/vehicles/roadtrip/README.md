# Perua RoadTrip

Modelos originais do RoadTrip, sob a licença MIT do [repositório](../../../LICENSE).
A carroceria parte do estudo de silhueta aprovado em `4ac08ec`, com proporções gerais
inspiradas na Parati CL 1994. A revisão mantém o acabamento cinza, sem texturas.

- `roadtrip_perua.blend` é a fonte editável. As coleções separam a carroceria e a cabine, a roda visual e a tampa.
- `roadtrip_carroceria.glb` usa a origem do chassi existente. No Godot, +Z aponta para a frente.
- `roadtrip_tampa.glb` usa a mesma origem no estado fechado. A cena compensa o deslocamento ao instanciar a tampa sob a dobradiça no teto.
- `roadtrip_roda.glb` usa o centro do cubo como pivô, gira no eixo X e tem 0,78 m de diâmetro. A mesma malha serve para a roda carregada ou instalada.

As cavas se alinham aos centros de roda existentes, com entre-eixos de 2,24 m.
Os dois bancos dianteiros, o banco traseiro, o vidro e o painel foram alinhados aos
quatro assentos e ao campo de visão da cabine. As medidas de colisão, a suspensão
e as âncoras de assentos e carga continuam na cena jogável.

Para verificar visualmente, instale R1 na garagem, embarque, use V e abra o
mapa coletado com M. Confira a dianteira em esterço para os dois lados e a roda
durante a passagem por um desnível. Depois de parar e desembarcar, use H atrás
da perua para guardar e tirar objetos de cada vaga.
