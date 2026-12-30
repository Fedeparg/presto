/// Elemento con un identificador único dentro de su lista. La API repite elementos
/// (la misma canción dos veces en una playlist) y `ForEach` no admite repetidos.
struct UniqueItem<Value: Identifiable>: Identifiable where Value.ID == String {
    let id: String
    let index: Int
    let value: Value
}

func uniqueItems<Value: Identifiable>(_ values: [Value]) -> [UniqueItem<Value>] where Value.ID == String {
    var seen = [String: Int](minimumCapacity: values.count)
    return values.enumerated().map { index, value in
        let repetition = seen[value.id, default: 0]
        seen[value.id] = repetition + 1
        return UniqueItem(id: repetition == 0 ? value.id : "\(value.id)#\(repetition)", index: index, value: value)
    }
}
