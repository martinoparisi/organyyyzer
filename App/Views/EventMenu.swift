import EventKit
import SwiftUI

// Azioni dal menu a pressione lunga degli eventi (griglia, giornata, elenco): elimina con conferma, duplica in un altro giorno.

extension View {
    /// Conferma prima di eliminare un evento dal calendario: per una routine, solo questa volta o anche le successive.
    func confirmDelete(_ event: Binding<EKEvent?>, error: Binding<String?>) -> some View {
        confirmationDialog("Eliminare «\(event.wrappedValue?.title ?? "")»?", isPresented: Binding(present: event),
                           titleVisibility: .visible, presenting: event.wrappedValue) { e in
            if e.hasRecurrenceRules {
                Button("Solo questa volta", role: .destructive) { remove(e, .thisEvent, error) }
                Button("Anche le successive", role: .destructive) { remove(e, .futureEvents, error) }
            } else {
                Button("Elimina", role: .destructive) { remove(e, .thisEvent, error) }
            }
        } message: { _ in
            Text("Sparisce dal Calendario, anche sugli altri dispositivi.")
        }
    }
}

@MainActor private func remove(_ e: EKEvent, _ span: EKSpan, _ message: Binding<String?>) {
    do { try Agenda.shared.store.remove(e, span: span, commit: true) } catch { message.wrappedValue = "Non eliminato: \(error.localizedDescription)" }
}

extension View {
    /// «Duplica → Altro giorno…»: stessa ora, nel giorno scelto.
    func duplicateSheet(_ event: Binding<EKEvent?>, error: Binding<String?>) -> some View {
        sheet(isPresented: Binding(present: event)) {
            if let e = event.wrappedValue { DuplicateSheet(event: e, error: error) }
        }
    }
}

private struct DuplicateSheet: View {
    let event: EKEvent
    @Binding var error: String?
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date.now

    var body: some View {
        NavigationStack {
            DatePicker("Giorno", selection: $day, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.calendar, Logic.calendar)
                .padding()
                .navigationTitle("Copia «\(event.title ?? "")»")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Duplica", action: copy) }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear { day = Logic.calendar.date(byAdding: .day, value: 1, to: event.startDate) ?? event.startDate }
    }

    private func copy() {
        let cal = Logic.calendar
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: event.startDate), to: cal.startOfDay(for: day)).day ?? 0
        do { try Agenda.shared.duplicate(event, days: days) } catch { self.error = "Copia non salvata: \(error.localizedDescription)" }
        dismiss()
    }
}
