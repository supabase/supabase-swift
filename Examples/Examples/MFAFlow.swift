//
//  MFAFlow.swift
//  Examples
//
//  Demonstrates multi-factor authentication (MFA) enrollment, verification, and management
//

import SVGView
import Supabase
import SwiftUI

enum MFAStatus {
  case unenrolled
  case unverified
  case verified
  case disabled

  var description: String {
    switch self {
    case .unenrolled:
      "User does not have MFA enrolled."
    case .unverified:
      "User has a verified MFA factor, but the session has not passed it yet."
    case .verified:
      "User has verified their MFA factor."
    case .disabled:
      "User has disabled their MFA factor. (Stale JWT.)"
    }
  }

  /// Only a verified factor counts as active MFA. A session below `aal2` must still verify it.
  static func current(_ supabase: SupabaseClient) async throws -> MFAStatus {
    let level = try await supabase.auth.mfa.assuranceLevel()
    let hasVerifiedFactor = !(try await supabase.auth.mfa.factors()).verified.isEmpty
    return switch (hasVerifiedFactor, level.currentLevel == .aal2) {
    case (true, true): .verified
    case (true, false): .unverified
    case (false, true): .disabled
    case (false, false): .unenrolled
    }
  }
}

struct MFAFlow: View {
  @State var status: MFAStatus

  var body: some View {
    NavigationStack {
      switch status {
      case .unenrolled:
        MFAEnrollView()
      case .unverified:
        MFAVerifyView()
      case .verified:
        MFAVerifiedView()
      case .disabled:
        MFADisabledView(status: $status)
      }
    }
  }
}

struct MFAEnrollView: View {
  @Environment(\.supabase) private var supabase
  @Environment(\.dismiss) private var dismiss
  @State private var verificationCode = ""

  @State private var enrollment: TOTPEnrollment?
  @State private var error: Error?
  @State private var isLoading = false

  var body: some View {
    List {
      Section {
        Text("Set up two-factor authentication using a TOTP authenticator app")
          .font(.caption)
          .foregroundColor(.secondary)
      }

      if let totp = enrollment {
        Section("QR Code") {
          VStack(spacing: 12) {
            SVGView(string: totp.qrCode)
              .frame(width: 200, height: 200)

            Text("Scan this QR code with your authenticator app")
              .font(.caption)
              .foregroundColor(.secondary)
              .multilineTextAlignment(.center)
          }
          .frame(maxWidth: .infinity)
        }

        Section("Manual Entry") {
          VStack(alignment: .leading, spacing: 8) {
            Text("Secret Key")
              .font(.caption)
              .foregroundColor(.secondary)
            Text(totp.secret)
              .font(.system(.body, design: .monospaced))
              .textSelection(.enabled)

            Text("URI")
              .font(.caption)
              .foregroundColor(.secondary)
              .padding(.top, 4)
            Text(totp.uri)
              .font(.system(.caption, design: .monospaced))
              .textSelection(.enabled)
              .lineLimit(3)
          }
        }
      }

      Section("Verification Code") {
        TextField("Enter 6-digit code", text: $verificationCode)
          .textContentType(.oneTimeCode)
          .autocorrectionDisabled()
          #if !os(macOS)
            .keyboardType(.numberPad)
            .textInputAutocapitalization(.never)
          #endif

        Text("Enter the code from your authenticator app")
          .font(.caption)
          .foregroundColor(.secondary)
      }

      if isLoading {
        Section {
          ProgressView("Enrolling MFA...")
        }
      }

      if let error {
        Section {
          ErrorText(error)
        }
      }

      Section("Code Examples") {
        CodeExample(
          code: """
            // Enroll in MFA
            let enrollment = try await supabase.auth.mfa.enrollTOTP()

            // enrollment contains:
            // - qrCode: SVG string for QR code
            // - secret: Secret key for manual entry
            // - uri: URI for authenticator apps
            """
        )

        CodeExample(
          code: """
            // Verify the enrollment
            try await supabase.auth.mfa.challengeAndVerify(
              factorID: enrollment.id,
              code: "123456"
            )
            """
        )
      }

      Section("About") {
        VStack(alignment: .leading, spacing: 8) {
          Text("Multi-Factor Authentication")
            .font(.headline)

          Text(
            "MFA adds an extra layer of security by requiring a second form of verification in addition to your password. Use any TOTP-compatible authenticator app."
          )
          .font(.caption)
          .foregroundColor(.secondary)

          Text("Compatible Apps:")
            .font(.subheadline)
            .padding(.top, 4)

          VStack(alignment: .leading, spacing: 4) {
            Label("Google Authenticator", systemImage: "checkmark.circle")
            Label("Authy", systemImage: "checkmark.circle")
            Label("1Password", systemImage: "checkmark.circle")
            Label("Microsoft Authenticator", systemImage: "checkmark.circle")
          }
          .font(.caption)
          .foregroundColor(.secondary)
        }
      }
    }
    .navigationTitle("Enroll MFA")
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel", role: .cancel) {
          dismiss()
        }
      }

      ToolbarItem(placement: .primaryAction) {
        Button("Enable") {
          enableButtonTapped()
        }
        .disabled(verificationCode.isEmpty || isLoading)
      }
    }
    .task {
      await enrollMFA()
    }
  }

  @MainActor
  private func enrollMFA() async {
    do {
      error = nil
      isLoading = true
      defer { isLoading = false }

      enrollment = try await supabase.auth.mfa.enrollTOTP()
    } catch {
      self.error = error
    }
  }

  @MainActor
  private func enableButtonTapped() {
    Task {
      do {
        error = nil
        isLoading = true
        defer { isLoading = false }

        try await supabase.auth.mfa.challengeAndVerify(
          factorID: enrollment!.id, code: verificationCode
        )
        dismiss()
      } catch {
        self.error = error
      }
    }
  }
}

struct MFAVerifyView: View {
  @Environment(\.supabase) private var supabase
  @Environment(\.dismiss) private var dismiss
  @State private var verificationCode = ""
  @State private var factor: Factor?
  @State private var challengeID: UUID?
  @State private var error: Error?
  @State private var isLoading = false

  private var isPhone: Bool { factor?.factorType == .phone }

  var body: some View {
    List {
      Section {
        if factor == nil {
          Text("No verified TOTP or phone factor to verify with.")
            .font(.caption)
            .foregroundColor(.secondary)
        } else if isPhone {
          Text("Send a code to your phone, then enter it to sign in")
            .font(.caption)
            .foregroundColor(.secondary)
          Button(challengeID == nil ? "Send code" : "Send a new code") {
            sendCodeButtonTapped()
          }
          .disabled(isLoading)
        } else {
          Text("Enter the verification code from your authenticator app to sign in")
            .font(.caption)
            .foregroundColor(.secondary)
        }
      }

      Section("Verification Code") {
        TextField("6-digit code", text: $verificationCode)
          .textContentType(.oneTimeCode)
          .autocorrectionDisabled()
          #if !os(macOS)
            .keyboardType(.numberPad)
            .textInputAutocapitalization(.never)
          #endif
      }

      if isLoading {
        Section {
          ProgressView("Verifying code...")
        }
      }

      if let error {
        Section {
          ErrorText(error)
        }
      }

      Section("Code Examples") {
        CodeExample(
          code: """
            // List all MFA factors
            let factors = try await supabase.auth.mfa.factors()

            // Get the TOTP factor
            guard let totpFactor = factors.verified.first(where: { $0.factorType == .totp }) else {
              return
            }

            // Verify with code from authenticator app
            try await supabase.auth.mfa.challengeAndVerify(
              factorID: totpFactor.id,
              code: "123456"
            )
            """
        )

        CodeExample(
          code: """
            // For a phone factor, the challenge sends the code
            let challenge = try await supabase.auth.mfa.challenge(factorID: phoneFactor.id)

            // Verify with the code from the message
            try await supabase.auth.mfa.verify(
              factorID: phoneFactor.id,
              challengeID: challenge.id,
              code: "123456"
            )
            """
        )
      }

      Section("About") {
        VStack(alignment: .leading, spacing: 8) {
          Text("MFA Verification Required")
            .font(.headline)

          Text(
            "Your account has MFA enabled. Please enter the 6-digit code from your authenticator app to complete sign in."
          )
          .font(.caption)
          .foregroundColor(.secondary)
        }
      }
    }
    .navigationTitle("Verify MFA")
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel", role: .cancel) {
          dismiss()
        }
      }

      ToolbarItem(placement: .primaryAction) {
        Button("Verify") {
          verifyButtonTapped()
        }
        .disabled(
          factor == nil || verificationCode.isEmpty || isLoading || (isPhone && challengeID == nil)
        )
      }
    }
    .task {
      await loadFactor()
    }
  }

  @MainActor
  private func loadFactor() async {
    do {
      let verified = try await supabase.auth.mfa.factors().verified
      factor =
        verified.first { $0.factorType == .totp } ?? verified.first { $0.factorType == .phone }
    } catch {
      self.error = error
    }
  }

  @MainActor
  private func sendCodeButtonTapped() {
    guard let factor else { return }
    Task {
      do {
        error = nil
        isLoading = true
        defer { isLoading = false }

        challengeID = try await supabase.auth.mfa.challenge(factorID: factor.id).id
      } catch {
        self.error = error
      }
    }
  }

  @MainActor
  private func verifyButtonTapped() {
    guard let factor else { return }
    Task {
      do {
        error = nil
        isLoading = true
        defer { isLoading = false }

        if let challengeID, isPhone {
          try await supabase.auth.mfa.verify(
            factorID: factor.id, challengeID: challengeID, code: verificationCode
          )
        } else {
          try await supabase.auth.mfa.challengeAndVerify(
            factorID: factor.id, code: verificationCode
          )
        }
        dismiss()
      } catch {
        self.error = error
      }
    }
  }
}

struct MFAVerifiedView: View {
  @Environment(\.supabase) private var supabase
  @Environment(AuthModel.self) private var auth

  var factors: [Factor] {
    (auth.user?.factors ?? []).filter { $0.status == .verified }
  }

  var body: some View {
    List {
      Section {
        Text("Manage your multi-factor authentication settings")
          .font(.caption)
          .foregroundColor(.secondary)
      }

      Section("Active MFA Factors") {
        if factors.isEmpty {
          Text("No MFA factors enrolled")
            .font(.caption)
            .foregroundColor(.secondary)
        } else {
          ForEach(factors) { factor in
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Image(systemName: "checkmark.shield.fill")
                  .foregroundColor(.green)

                VStack(alignment: .leading, spacing: 2) {
                  Text(factor.friendlyName ?? "TOTP Factor")
                    .font(.headline)
                  Text("Status: \(factor.status.rawValue)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
              }

              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Text("ID:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                  Text(factor.id.uuidString)
                    .font(.system(.caption, design: .monospaced))
                }

                HStack {
                  Text("Type:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                  Text(factor.factorType.rawValue)
                    .font(.caption)
                }
              }
              .padding(.top, 4)
            }
            .padding(.vertical, 4)
          }
          .onDelete { indexSet in
            Task {
              await deleteFactor(at: indexSet)
            }
          }
        }
      }

      Section("Code Examples") {
        CodeExample(
          code: """
            // List all MFA factors
            let factors = try await supabase.auth.mfa.factors()

            // Read the current user's factors from the observable model
            let userFactors = auth.user?.factors ?? []
            """
        )

        CodeExample(
          code: """
            // Unenroll (remove) an MFA factor
            try await supabase.auth.mfa.unenroll(factorID: factor.id)
            """
        )
      }

      Section("About") {
        VStack(alignment: .leading, spacing: 8) {
          Text("MFA Factor Management")
            .font(.headline)

          Text(
            "You can manage your enrolled MFA factors here. Swipe left on a factor to remove it. Each factor provides an additional layer of security for your account."
          )
          .font(.caption)
          .foregroundColor(.secondary)

          Text("Security Tips:")
            .font(.subheadline)
            .padding(.top, 4)

          VStack(alignment: .leading, spacing: 4) {
            Label("Keep your authenticator app secure", systemImage: "lock.fill")
            Label("Back up your secret keys safely", systemImage: "key.fill")
            Label("Don't share verification codes", systemImage: "eye.slash.fill")
            Label("Consider multiple factors for backup", systemImage: "plus.circle.fill")
          }
          .font(.caption)
          .foregroundColor(.secondary)
        }
      }
    }
    .navigationTitle("MFA Settings")
  }

  @MainActor
  private func deleteFactor(at indexSet: IndexSet) async {
    do {
      let factorsToRemove = indexSet.map { factors[$0] }
      for factor in factorsToRemove {
        try await supabase.auth.mfa.unenroll(factorID: factor.id)
      }
    } catch {
      debug("Failed to unenroll factor: \(error)")
    }
  }
}

struct MFADisabledView: View {
  @Environment(\.supabase) private var supabase
  @Binding var status: MFAStatus
  @State private var error: Error?
  @State private var isLoading = false

  var body: some View {
    List {
      Section {
        Text(MFAStatus.disabled.description)
          .foregroundColor(.orange)
        Button("Refresh session") {
          refreshButtonTapped()
        }
        .disabled(isLoading)
      }

      if let error {
        Section {
          ErrorText(error)
        }
      }

      Section("Code Examples") {
        CodeExample(
          code: """
            // Re-authenticate to refresh JWT
            try await supabase.auth.refreshSession()
            """
        )
      }

      Section("About") {
        VStack(alignment: .leading, spacing: 8) {
          Text("MFA Disabled")
            .font(.headline)

          Text(
            "Your MFA factor has been disabled. This typically happens when your authentication token (JWT) is stale. Please refresh your session to re-enable MFA."
          )
          .font(.caption)
          .foregroundColor(.secondary)
        }
      }
    }
    .navigationTitle("MFA Disabled")
  }

  @MainActor
  private func refreshButtonTapped() {
    Task {
      do {
        error = nil
        isLoading = true
        defer { isLoading = false }

        try await supabase.auth.refreshSession()
        status = try await MFAStatus.current(supabase)
      } catch {
        self.error = error
      }
    }
  }
}
