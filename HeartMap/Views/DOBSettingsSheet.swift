import SwiftUI

/// Modal sheet for entering / updating the user's date of birth. Age
/// drives the RHR-score age shift and the header subtitle in the Health
/// view. Persisted via the caller's `@AppStorage("heartmap.dob")` ISO
/// string binding; this sheet only owns the in-progress picker state.
///
/// Settable at any time — there's no "first run" gating. The Health tab
/// just shows a friendly prompt asking the user to set it if none is
/// stored yet.
struct DOBSettingsSheet: View {
    /// Caller-owned binding to the persisted DOB (nil means unset).
    @Binding var dob: Date?
    @Environment(\.dismiss) private var dismiss

    @State private var workingDOB: Date = Self.defaultDOB

    /// If no DOB is stored yet, we preload the picker with a sensible
    /// default rather than whatever "today" happens to be. Matches the
    /// owner's actual DOB so the demo / first-run screenshots make
    /// sense immediately.
    private static let defaultDOB: Date = {
        var c = DateComponents()
        c.year = 1965; c.month = 10; c.day = 30
        c.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: c) ?? Date()
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.06, blue: 0.12),
                             Color(red: 0.02, green: 0.02, blue: 0.05)],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DATE OF BIRTH")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.45))
                            .tracking(1.0)
                        Text("Used to calibrate your resting heart-rate score against age-appropriate norms.")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)

                    DatePicker(
                        "Date of birth",
                        selection: $workingDOB,
                        in: Self.pickerRange,
                        displayedComponents: [.date]
                    )
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .colorScheme(.dark)
                    .tint(.white)
                    .padding(.horizontal, 12)

                    disclaimer
                        .padding(.horizontal, 20)

                    Spacer()
                }
                .padding(.top, 18)
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        dob = workingDOB
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if let existing = dob { workingDOB = existing }
            }
        }
    }

    private var disclaimer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("A note on accuracy")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
            Text("""
            The Heart Score is an approximate indication of cardiovascular health \
            based on published research (AHA Life's Essential 8, Lee 2019 step \
            meta-analysis, Health eHeart resting heart rate norms). It is not \
            medical advice. Changes in your score are informational — consult a \
            clinician about any concern.
            """)
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.25))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
    }

    /// Reasonable calendar bounds — at least old enough to have a heart
    /// rate worth tracking, not set in the future.
    private static let pickerRange: ClosedRange<Date> = {
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let oldest = cal.date(byAdding: .year, value: -120, to: now) ?? now
        let youngest = cal.date(byAdding: .year, value: -10, to: now) ?? now
        return oldest...youngest
    }()
}
