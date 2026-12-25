import Foundation

private enum Field: String, CodingKey {
  case id, name, caption, label, change, hash, width, height, version
  case schema, author, project, branch, session, round, token, title, message, text, created, images
  case revision_number, version_id, parent_version_id, removed
  case groups, diagram, members, layout
}
extension KeyedDecodingContainer where K == Field {
  fileprivate func text(_ key: Field) -> String? {
    guard let s = try? decode(String.self, forKey: key),
      !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return s
  }
}
extension Post.Project {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Field.self)
    id = try c.decode(String.self, forKey: .id)
    name = c.text(.name) ?? id
  }
}
extension Post.Screen {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Field.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    guard !id.isEmpty,
      name.range(of: #"^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*[.]png$"#, options: .regularExpression) != nil
    else { throw ExchangeError.invalid }
    caption = c.text(.caption) ?? c.text(.label) ?? id
    change = c.text(.change) ?? ""
    hash = try c.decodeIfPresent(String.self, forKey: .hash) ?? ""
    width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
    height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
    versionID = c.text(.version_id)
    parentVersionID = c.text(.parent_version_id)
    if let n = try? c.decode(Int.self, forKey: .revision_number), n > 0 && n < 9_007_199_254_740_992
    {
      revision = n
    }
    if let v = try? c.decode(Int.self, forKey: .version), v > 0 && v < 9_007_199_254_740_992 {
      version = v
    }
  }
}
private struct GroupItem: Decodable {
  let group: Post.CandidateSet?
  init(from decoder: Decoder) throws {
    guard let c = try? decoder.container(keyedBy: Field.self),
      let members = try? c.decode([String].self, forKey: .members)
    else {
      group = nil
      return
    }
    let id = c.text(.id) ?? "group-" + String((decoder.codingPath.last?.intValue ?? 0) + 1)
    group = .init(
      id: id, title: c.text(.title) ?? c.text(.label) ?? id, layout: c.text(.layout) ?? "row",
      members: members)
  }
}

extension Post {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Field.self)
    schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 1
    session = try c.decodeIfPresent(String.self, forKey: .session) ?? ""
    round = try c.decodeIfPresent(String.self, forKey: .round) ?? ""
    token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
    project = try c.decodeIfPresent(Project.self, forKey: .project) ?? Project(id: "", name: "")
    author = c.text(.author)
    branch = c.text(.branch)
    title = c.text(.title) ?? ""
    message = c.text(.message) ?? c.text(.text) ?? ""
    created = c.text(.created) ?? ""
    removed = (try? c.decode([String].self, forKey: .removed)) ?? []
    images = try c.decode([Screen].self, forKey: .images)
    let ids = Set(images.map(\.id))
    guard ids.count == images.count, Set(images.map(\.name)).count == images.count else {
      throw ExchangeError.invalid
    }
    if let raw = try? c.decode([GroupItem].self, forKey: .groups) {
      var occupied = Set<String>()
      var keys = Set<String>()
      groups = raw.compactMap { item in
        guard let group = item.group, !keys.contains(group.id) else { return nil }
        let members = group.members.filter { ids.contains($0) && occupied.insert($0).inserted }
        guard !members.isEmpty else { return nil }
        keys.insert(group.id)
        return CandidateSet(
          id: group.id, title: group.title, layout: group.layout, members: members)
      }
    }
    diagram = try? c.decode(PostDiagram.self, forKey: .diagram)
  }
}
