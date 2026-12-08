# Recursos provisórios da navegação

O [mapa editável](source/paper_map.svg) representa os dois ramais e os marcos
da cena. A torre e o rádio da garagem usam geometria original.

## Traçado da Posse

© [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), dados
sob ODbL. O recorte usado cobre −43,092 a −43,063 de longitude e −22,267 a
−22,241 de latitude, em Posse, Petrópolis.

- **Aproximação:** uma curva da [Avenida Noemia Alves Rattes](https://www.openstreetmap.org/way/478862132).
  A [travessia mapeada na região](https://www.openstreetmap.org/way/478862131)
  inspirou a ponte do jogo.
- **Bifurcação e reencontro:** o circuito do Juruá forneceu dois caminhos entre
  os mesmos cruzamentos. A [Rua do Jurua](https://www.openstreetmap.org/way/374812755)
  inspirou o atalho. A combinação da [Estrada do Jurua](https://www.openstreetmap.org/way/691794147)
  com a [Rua Antônio de Sa Marques](https://www.openstreetmap.org/way/691794150)
  inspirou o contorno pelo vale.

As linhas foram reamostradas pela distância ao longo da via e comprimidas para
caber no percurso do RoadTrip. Superfícies, altitudes, posto, córrego, torre,
casa e antena foram posicionados para a jogabilidade. O mapa usa distâncias
esquemáticas e mantém a coleta e a consulta por M.

As duas falas provisórias (`garage_radio.wav` e `repeater_radio.wav`) foram
sintetizadas localmente com Piper e o modelo Faber pt_BR, do conjunto Nabu
Casa, com filtro de rádio e ruído leve. As duas usam o mesmo ganho do rádio. A [ficha do modelo](https://huggingface.co/rhasspy/piper-voices/blob/v1.0.0/pt/pt_BR/faber/medium/MODEL_CARD)
identifica a licença CC0 do conjunto de voz. A build contém apenas o áudio final,
sem modelo nem ferramenta de síntese. A voz é provisória para o playtest.
