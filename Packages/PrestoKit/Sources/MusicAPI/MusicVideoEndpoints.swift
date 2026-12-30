extension APIRequest where Response == Page<MusicVideo> {
    /// Videoclip del catálogo que corresponde a uno de la biblioteca (`i.…`). Vacía o 404 si no está en el catálogo.
    public static func libraryMusicVideoCatalog(id: String) -> Self {
        Self(path: APIPath.library("music-videos", id, "catalog"))
    }

    /// El mismo videoclip con el número que tenga en la tienda de la cuenta.
    public static func musicVideos(equivalentTo id: String) -> Self {
        Self(path: APIPath.catalog("music-videos"), parameters: ["filter[equivalents]": id])
    }
}
