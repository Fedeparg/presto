extension APIRequest where Response == Page<MusicVideo> {
    /// Uno de la biblioteca (`i.…`). 404 si ya no está en ella: es la manera de saberlo, porque quitar uno que
    /// no está contesta 500.
    public static func libraryMusicVideo(id: String) -> Self {
        Self(path: APIPath.library("music-videos", id))
    }

    /// Videoclip del catálogo que corresponde a uno de la biblioteca (`i.…`). Vacía o 404 si no está en el catálogo.
    public static func libraryMusicVideoCatalog(id: String) -> Self {
        Self(path: APIPath.library("music-videos", id, "catalog"))
    }

    /// El mismo videoclip con el número que tenga en la tienda de la cuenta.
    public static func musicVideos(equivalentTo id: String) -> Self {
        Self(path: APIPath.catalog("music-videos"), parameters: ["filter[equivalents]": id])
    }
}
