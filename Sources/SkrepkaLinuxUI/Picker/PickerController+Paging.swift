extension PickerController {
    /// Asks for a further page of blank history once the end of the list is
    /// reached, by scrolling or by the keyboard. A hidden picker asks for
    /// nothing.
    func reachedEnd() {
        guard isVisible,
            let next = paging.afterEnd(shown: model.rows.count, total: model.total, query: model.query)
        else { return }
        paging = next
        link.showHistory(limit: next.limit)
    }
}
