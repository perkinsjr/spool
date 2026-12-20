import Foundation

enum SortSection: String {
    case movies, shows, search, watchlist, library

    var options: [MediaSort] {
        let common: [MediaSort] = [.newest, .oldest, .title, .reverseTitle, .rating]
        switch self {
        case .movies, .shows: return [.popular] + common
        case .search: return [.relevance] + common
        case .watchlist: return [.recent] + common
        case .library: return [.recent, .played] + common + [.size]
        }
    }
}

enum MediaSort: String {
    case popular, relevance, recent, played, size, newest, oldest, title, reverseTitle, rating

    var label: String {
        switch self {
        case .popular: "Popular"
        case .relevance: "Relevance"
        case .recent: "Recently added"
        case .played: "Last played"
        case .size: "File size"
        case .newest: "Release date · Newest"
        case .oldest: "Release date · Oldest"
        case .title: "Title A–Z"
        case .reverseTitle: "Title Z–A"
        case .rating: "Highest rated"
        }
    }

    var byDate: Bool { self == .newest || self == .oldest }

    func detail(_ title: Title?) -> String? {
        guard let title else { return nil }
        if byDate, !title.releaseLabel.isEmpty { return title.releaseLabel }
        if self == .rating, rank(title, name: title.name) != nil { return "★ " + title.rating }
        return nil
    }

    func titles(_ items: [Title]) -> [Title] {
        ordered(items, name: \.name, title: { $0 })
    }

    // Sort the full set of loaded results without mutating provider order or pagination.
    func ordered<T>(_ items: [T], name: (T) -> String, title: (T) -> Title?) -> [T] {
        if self == .title || self == .reverseTitle {
            let direction: ComparisonResult = self == .title ? .orderedAscending : .orderedDescending
            return items.sorted { name($0).localizedStandardCompare(name($1)) == direction }
        }
        guard byDate || self == .rating else { return items }
        let ranked = items.map { item in
            (item: item, name: name(item), value: rank(title(item), name: name(item)))
        }
        return ranked.sorted { a, b in
            if a.value == b.value { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            guard let left = a.value else { return false }
            guard let right = b.value else { return true }
            return self == .oldest ? left < right : left > right
        }.map(\.item)
    }

    private func rank(_ title: Title?, name: String) -> Double? {
        if self == .rating {
            guard let rating = Double(title?.rating ?? ""), rating > 0, rating <= 10 else { return nil }
            return rating
        }
        if let day = title?.released { return day.timeIntervalSince1970 }
        // Series ranges start with the premiere year. Imports often carry a year
        // in the filename, but a resolution like 1920x1080 is not a release year.
        let year = title.map { String($0.year.trimmed.prefix(4)) } ??
            name.firstCapture(#"[ ._(\[-]((?:18[89]|19[0-9]|20[0-9])[0-9])(?=$|[ ._)\]-])"#)
        guard let year, year.count == 4, year != "0000" else { return nil }
        return Title.releaseDay(year + "-01-01")?.timeIntervalSince1970
    }
}

extension AppModel {
    func sortOrder(for section: SortSection) -> MediaSort {
        if let raw = state.sortOrders?[section.rawValue], let saved = MediaSort(rawValue: raw),
           section.options.contains(saved) { return saved }
        return section.options[0]
    }

    func setSortOrder(_ order: MediaSort, for section: SortSection) {
        guard section.options.contains(order), order != sortOrder(for: section) else { return }
        if state.sortOrders == nil { state.sortOrders = [:] }
        state.sortOrders?[section.rawValue] = order.rawValue
        save()
    }
}
