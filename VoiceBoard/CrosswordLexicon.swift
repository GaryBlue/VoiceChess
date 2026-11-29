import Foundation

/// Immutable after construction; shared by background move searches.
nonisolated final class CrosswordLexicon: Sendable {
	static let version = "crossword-v1"
	static let shared: CrosswordLexicon? = {
		guard let url = Bundle.main.url(forResource: "crossword-lexicon-v1", withExtension: "tsv"),
			  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
		return CrosswordLexicon(text: text)
	}()

	struct Node: Sendable {
		var children: [UInt8: Int] = [:]
		var tier: Int? = nil
	}
	let nodes: [Node]
	let wordCount: Int

	init(text: String) {
		var nodes = [Node()]
		var count = 0
		for line in text.split(whereSeparator: \.isNewline) {
			let fields = line.split(separator: "\t")
			guard let word = fields.first, (2...15).contains(word.utf8.count),
				  word.utf8.allSatisfy({ (65...90).contains($0) }) else { continue }
			var index = 0
			for letter in word.utf8 {
				if let next = nodes[index].children[letter] { index = next }
				else {
					let next = nodes.count
					nodes.append(Node())
					nodes[index].children[letter] = next
					index = next
				}
			}
			if nodes[index].tier == nil { count += 1 }
			nodes[index].tier = fields.count > 1 ? Int(fields[1]) ?? 2 : 2
		}
		self.nodes = nodes
		self.wordCount = count
	}

	func tier(_ letters: [UInt8]) -> Int? {
		var index = 0
		for letter in letters {
			guard let next = nodes[index].children[letter] else { return nil }
			index = next
		}
		return nodes[index].tier
	}
	func contains(_ word: String) -> Bool { tier(Array(word.uppercased().utf8)) != nil }
}
