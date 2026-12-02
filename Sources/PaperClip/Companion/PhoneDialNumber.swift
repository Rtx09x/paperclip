struct PhoneDialNumber: Sendable {
    let value: String

    init?(_ input: String) {
        let value = input.filter { !" ()-.  ".contains($0) }
        let digits = value.first == "+" ? value.dropFirst() : value[...]
        guard (3...18).contains(digits.count),
              digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        self.value = value
    }
}
