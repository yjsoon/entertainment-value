import Foundation

/// Albums from Apple's public music catalogue. No key needed.
nonisolated struct AppleMusicMetadataProvider: MetadataProvider {
    let id = MetadataProviderID.appleMusic
    let supportedMediaTypes: Set<MetadataMediaType> = [.music]
    let attribution: MetadataAttribution? = MetadataAttribution(
        label: "Album details from Apple Music",
        notice: nil,
        url: URL(string: "https://music.apple.com")!
    )
    let availability = MetadataProviderAvailability.available

    private let httpClient: any HTTPClient

    init(httpClient: any HTTPClient) {
        self.httpClient = httpClient
    }

    func featured(_ request: MetadataDiscoveryRequest) async throws -> MetadataSearchPage {
        try validate(request, availability: availability)
        throw MetadataProviderError.invalidRequest(provider: id)
    }

    func search(_ request: MetadataSearchRequest) async throws -> MetadataSearchPage {
        try validate(request)
        var queryItems = [
            URLQueryItem(name: "term", value: request.trimmedQuery),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: String(request.limit)),
        ]
        if let country = request.countryCode?.metadataNilIfBlank {
            queryItems.append(URLQueryItem(name: "country", value: country))
        }
        let response = try await httpClient.send(makeRequest(path: "/search", queryItems: queryItems))
        let payload = try decode(AppleMusicResponse.self, from: response.data)
        let results = payload.results.compactMap(makeResult)
        return MetadataSearchPage(results: results, page: 1, totalPages: 1, totalResults: results.count)
    }

    /// The album with its tracks, so its length is known.
    func details(for result: MetadataSearchResult) async throws -> MetadataItemDetails {
        try validateOwnership(of: result)
        let response = try await httpClient.send(
            makeRequest(
                path: "/lookup",
                queryItems: [
                    URLQueryItem(name: "id", value: result.id.externalID),
                    URLQueryItem(name: "entity", value: "song"),
                    // Lookup stops at 50 tracks unless asked for more.
                    URLQueryItem(name: "limit", value: "200"),
                ]
            )
        )
        let payload = try decode(AppleMusicResponse.self, from: response.data)
        var album = payload.results.first { $0.wrapperType == "collection" }.flatMap(makeResult) ?? result
        let tracks = payload.results.filter { $0.wrapperType == "track" }
        let times = tracks.compactMap(\.trackTimeMillis)
        let milliseconds = times.reduce(0, +)
        // A box set past the lookup limit, or tracks without times, would
        // give a short length, so unless every track is there with a time
        // the length stays unknown.
        let complete = times.count == tracks.count
            && album.episodeCount.map { tracks.count >= $0 } == true
        if milliseconds > 0, complete {
            album = album.with(durationMinutes: Int((Double(milliseconds) / 60_000).rounded()))
        }
        var facts = [MetadataFact]()
        if let count = album.episodeCount { facts.append(MetadataFact(label: "Tracks", value: String(count))) }
        return MetadataItemDetails(
            result: album,
            websiteURL: album.sourceURL,
            facts: facts,
            artworkURLs: [album.coverImageURL].compactMap(\.self)
        )
    }

    private func makeRequest(path: String, queryItems: [URLQueryItem]) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = path
        components.queryItems = queryItems
        guard let url = components.url else {
            throw MetadataProviderError.invalidRequest(provider: id)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func makeResult(_ item: AppleMusicResult) -> MetadataSearchResult? {
        guard item.wrapperType == nil || item.wrapperType == "collection",
              let collectionID = item.collectionID,
              let title = item.collectionName?.metadataNilIfBlank
        else { return nil }
        // Apple's 100-point artwork URL also serves larger sizes.
        let large = item.artworkURL100?.replacingOccurrences(of: "100x100", with: "600x600")
        return MetadataSearchResult(
            id: MetadataResultID(provider: id, externalID: String(collectionID)),
            mediaType: .music,
            title: title,
            subtitle: item.artistName?.metadataNilIfBlank,
            creators: [item.artistName].compactMap(\.self).metadataDeduplicated,
            overview: nil,
            releaseYear: metadataYear(from: item.releaseDate),
            coverImageURL: metadataURL(large ?? item.artworkURL100),
            thumbnailImageURL: metadataURL(item.artworkURL100),
            sourceURL: metadataURL(item.collectionViewURL),
            feedURL: nil,
            genres: [item.primaryGenreName].compactMap(\.self).metadataDeduplicated,
            pageCount: nil,
            durationMinutes: nil,
            seasonCount: nil,
            episodeCount: item.trackCount,
            platformNames: []
        )
    }
}

private nonisolated struct AppleMusicResponse: Decodable, Sendable {
    let results: [AppleMusicResult]
}

private nonisolated struct AppleMusicResult: Decodable, Sendable {
    let wrapperType: String?
    let collectionID: Int?
    let collectionName: String?
    let artistName: String?
    let artworkURL100: String?
    let collectionViewURL: String?
    let releaseDate: String?
    let primaryGenreName: String?
    let trackCount: Int?
    let trackTimeMillis: Int?

    enum CodingKeys: String, CodingKey {
        case wrapperType, collectionName, artistName, releaseDate, primaryGenreName, trackCount, trackTimeMillis
        case collectionID = "collectionId"
        case artworkURL100 = "artworkUrl100"
        case collectionViewURL = "collectionViewUrl"
    }
}
