import SwiftUI

struct ShoppingListView: View {
    @StateObject private var model = ShoppingListViewModel()
    @State private var completedItemMessage: String?
    @State private var isCompletedExpanded = false
    @State private var clearAction: ClearAction?
    @State private var showingClearConfirmation = false

    private enum ClearAction: Equatable {
        case completed
        case all
    }

    private var categoriesWithItems: [ShoppingCategory] {
        ShoppingCategory.allCases.filter { category in
            model.activeItems.contains { ($0.category ?? .other) == category }
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField("Add item …", text: $model.newItemTitle)
                            .textInputAutocapitalization(.sentences)
                            .submitLabel(.done)
                            .onSubmit { Task { await model.addItem() } }
                        Button {
                            Task { await model.addItem() }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(FamiljenTheme.navy)
                        }
                        .disabled(model.newItemTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isSaving)
                        .accessibilityLabel("Add item")
                    }
                    if !model.suggestions.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(model.suggestions) { suggestion in
                                HStack(spacing: 8) {
                                    Button {
                                        Task { await model.addSuggestion(suggestion) }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: suggestion.category.symbol)
                                                .foregroundStyle(FamiljenTheme.champagneDeep)
                                                .frame(width: 22)
                                            Text(suggestion.title)
                                                .foregroundStyle(FamiljenTheme.ink)
                                            Spacer()
                                            Text(suggestion.category.title)
                                                .font(.caption)
                                                .foregroundStyle(FamiljenTheme.muted)
                                            Image(systemName: "plus")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(FamiljenTheme.navy)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(model.isSaving)

                                    Button {
                                        Task {
                                            let isFavorite = !model.favoriteSuggestions.contains { $0.id == suggestion.id }
                                            await model.setFavorite(suggestion, isFavorite: isFavorite)
                                        }
                                    } label: {
                                        Image(systemName: model.favoriteSuggestions.contains { $0.id == suggestion.id } ? "star.fill" : "star")
                                            .foregroundStyle(FamiljenTheme.champagneDeep)
                                            .frame(width: 34, height: 40)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(model.favoriteSuggestions.contains { $0.id == suggestion.id } ? "Remove from favorites" : "Save as a favorite")
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                if suggestion.id != model.suggestions.last?.id {
                                    Divider().overlay(FamiljenTheme.sand)
                                }
                            }
                        }
                        .background(.white, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(FamiljenTheme.sand, lineWidth: 1))
                        .accessibilityLabel("Item suggestions")
                    }

                    Menu {
                        Picker("Kategori", selection: $model.selectedCategory) {
                            ForEach(ShoppingCategory.allCases) { category in
                                Label(category.title, systemImage: category.symbol).tag(category)
                            }
                        }
                    } label: {
                        Label(model.selectedCategory.title, systemImage: model.selectedCategory.symbol)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(FamiljenTheme.navy)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(FamiljenTheme.sand.opacity(0.45), in: Capsule())
                    }
                    .accessibilityLabel("Choose a category for the new item")
                }
                .padding(.vertical, 4)
            }

            if !model.favoriteSuggestions.isEmpty {
                Section {
                    ForEach(model.favoriteSuggestions) { suggestion in
                        HStack(spacing: 10) {
                            Button {
                                Task { await model.addSuggestion(suggestion) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: suggestion.category.symbol)
                                        .foregroundStyle(FamiljenTheme.champagneDeep)
                                        .frame(width: 22)
                                    Text(suggestion.title)
                                        .foregroundStyle(FamiljenTheme.ink)
                                    Spacer()
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(FamiljenTheme.navy)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(model.isSaving)

                            Button {
                                Task { await model.setFavorite(suggestion, isFavorite: false) }
                            } label: {
                                Image(systemName: "star.slash")
                                    .foregroundStyle(FamiljenTheme.muted)
                                    .frame(width: 34, height: 40)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove from favorites")
                        }
                    }
                } header: {
                    Label("Favoriter", systemImage: "star.fill")
                }
            }

            if model.activeItems.isEmpty && model.completedItems.isEmpty && !model.isLoading {
                ContentUnavailableView(
                    "Listan är tom",
                    systemImage: "basket",
                    description: Text("Add the things you need to buy. The list is stored on this iPhone until iCloud sharing is enabled.")
                )
                .listRowBackground(Color.clear)
            }

            ForEach(categoriesWithItems) { category in
                Section {
                    ForEach(model.activeItems.filter { ($0.category ?? .other) == category }) { item in
                        itemRow(item)
                    }
                } header: {
                    Label(category.title, systemImage: category.symbol)
                        .familjenScaledFont(size: 14, weight: .semibold)
                }
            }

            if !model.completedItems.isEmpty {
                Section {
                    if isCompletedExpanded {
                        ForEach(model.completedItems) { item in
                            itemRow(item)
                        }
                    }
                } header: {
                    HStack(spacing: 10) {
                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                isCompletedExpanded.toggle()
                            }
                        } label: {
                            HStack {
                                Label("Handlat", systemImage: "checkmark.circle")
                                Text("\(model.completedItems.count)")
                                    .foregroundStyle(FamiljenTheme.muted)
                                Spacer()
                                Image(systemName: isCompletedExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isCompletedExpanded ? "Dölj handlade varor" : "Visa handlade varor")

                        Menu {
                            Button(role: .destructive) {
                                clearAction = .completed
                                showingClearConfirmation = true
                            } label: {
                                Label("Rensa handlade", systemImage: "checkmark.circle")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .padding(.horizontal, 6)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Purchased item options")
                    }
                    .familjenScaledFont(size: 14, weight: .semibold)
                }
            }

            if let error = model.errorMessage {
                Section {
                    Text(error)
                        .familjenScaledFont(size: 14)
                        .foregroundStyle(.red)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FamiljenTheme.paper)
        .frame(maxWidth: 1000)
        .frame(maxWidth: .infinity)
        .navigationTitle(model.listTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        clearAction = .all
                        showingClearConfirmation = true
                    } label: {
                        Label("Rensa hela listan", systemImage: "trash")
                    }
                    .disabled(model.items.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(FamiljenTheme.navy)
                }
                .accessibilityLabel("Shopping list options")
            }
        }
        .confirmationDialog(
            clearAction == .all ? "Rensa hela inköpslistan?" : "Rensa handlade varor?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button(clearAction == .all ? "Rensa hela listan" : "Rensa handlade", role: .destructive) {
                Task {
                    let didSucceed: Bool
                    if clearAction == .all {
                        didSucceed = await model.clearAll()
                        if didSucceed { isCompletedExpanded = false }
                    } else {
                        didSucceed = await model.clearCompleted()
                    }
                    if didSucceed {
                        completedItemMessage = clearAction == .all
                            ? "Inköpslistan är rensad"
                            : "Handlade varor är borttagna"
                    }
                    clearAction = nil
                }
            }
            Button("Avbryt", role: .cancel) { clearAction = nil }
        } message: {
            Text(clearAction == .all
                ? "Alla varor, både att handla och redan handlade, tas bort permanent."
                : "Alla markerade varor tas bort från listan.")
        }
        .overlay {
            if model.isLoading && model.items.isEmpty {
                ProgressView("Hämtar inköpslistan …")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let completedItemMessage {
                HStack(spacing: 10) {
                    Text(completedItemMessage)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FamiljenTheme.ink)
                    Spacer()
                    Button {
                        self.completedItemMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(FamiljenTheme.muted)
                    }
                    .accessibilityLabel("Close confirmation")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(FamiljenTheme.sand, lineWidth: 1))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .onDisappear { Task { await model.stopRealtime() } }
    }

    private func itemRow(_ item: ShoppingItem) -> some View {
        Button {
            Task {
                let didSucceed = await model.setChecked(item, checked: !item.isChecked)
                if didSucceed {
                    completedItemMessage = item.isChecked
                        ? "\(item.title) tillbaka på listan"
                        : "✓  \(item.title) markerad som handlad"
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isChecked ? FamiljenTheme.navy : FamiljenTheme.muted)

                Text(item.title)
                    .familjenScaledFont(size: 16, weight: .medium)
                    .foregroundStyle(item.isChecked ? FamiljenTheme.muted : FamiljenTheme.ink)
                    .strikethrough(item.isChecked)
                    .lineLimit(2)
                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isChecked ? "Lägg tillbaka \(item.title)" : "Markera \(item.title) som handlad")
        .swipeActions {
            Button(role: .destructive) {
                Task { await model.delete(item) }
            } label: {
                Label("Ta bort", systemImage: "trash")
            }
        }
    }
}
