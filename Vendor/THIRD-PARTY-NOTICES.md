# Dependencias y referencias

Los binarios de libtorrent, Boost y VLCKit incluyen sus licencias en esta carpeta.

Los adaptadores nativos de YTS, EZTV, Knaben y YIFY se portaron y adaptaron de los transportes publicados en [Magnetio](https://github.com/peterdsp/Magnetio). Se modificaron para Swift y tvOS, con consultas por IMDb, validación de episodio, límites de tiempo y registro de resultados. La licencia Apache 2.0 de ese proyecto se conserva en [Magnetio-LICENSE.txt](Magnetio-LICENSE.txt).

La consulta de Magnetio como complemento usa su protocolo público Stremio. Su servidor implementa los demás proveedores seleccionados en el manifiesto y el proxy de subtítulos.

El puente BitTorrent usa [libtorrent 2.0.12](https://github.com/arvidn/libtorrent/tree/v2.0.12), con licencia BSD. Su distribución incluye [Boost](https://www.boost.org/), con Boost Software License.

El reproductor adicional es [VideoLAN VLCKit](https://github.com/videolan/vlckit), distribuido bajo LGPL 2.1. Los binarios oficiales de VLCKit se empaquetan como framework dinámico.

Big Buck Bunny y Sintel son películas de [Blender Studio](https://studio.blender.org/films/). Las fuentes de prueba y sus subtítulos públicos se consultan mediante [WebTorrent](https://github.com/webtorrent/webtorrent/blob/master/docs/free-torrents.md).

## Laya Core ML y pesos Laya

El camino nativo de decisiones `noul`, las máscaras y el formato de preguntas se portaron a Swift a partir de [laya-coreml](https://github.com/mizorewww/laya-coreml), Apache-2.0. Se incluyen su LICENSE y NOTICE. El modelo público `aac6fef/laya-multilingual-coreml-ane-w8` se fija a la revisión `7503714810747a879b1e310074a9398bc573e739` y se verifica con los SHA256 del manifiesto. Los pesos originales son de Convai Innovations y colaboradores de Laya. Sus LICENSE y NOTICE se distribuyen dentro del directorio de recursos descargado. El tokenizador Swift implementa Metaspace y BPE y se contrasta con el tokenizador original.
