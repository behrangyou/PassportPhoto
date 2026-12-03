import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraModel()

    @State private var showCamera = false
    @State private var isProcessing = false
    @State private var passportPhoto: UIImage?
    @State private var printSheet: UIImage?
    @State private var errorMessage: String?
    @State private var savedMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                if let photo = passportPhoto, let sheet = printSheet {
                    resultView(photo: photo, sheet: sheet)
                } else {
                    homeView
                }

                if isProcessing {
                    Color.black.opacity(0.5).ignoresSafeArea()
                    ProgressView("Processing photo…")
                        .padding(24)
                        .background(.regularMaterial)
                        .cornerRadius(12)
                }
            }
            .navigationTitle("ID Photo 35×45")
            .fullScreenCover(isPresented: $showCamera) {
                CameraScreen(camera: camera) { image in
                    process(image)
                }
            }
            .alert("Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: Home

    private var homeView: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "person.crop.rectangle")
                .font(.system(size: 90))
                .foregroundColor(.accentColor)
            Text("Take an ID / passport photo")
                .font(.title2).bold()
            Text("• Plain light, face the light\n• Neutral expression, mouth closed\n• Remove glasses and hats\n• Fit your head inside the oval")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Button {
                showCamera = true
            } label: {
                Label("Open camera", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.accentColor)
                    .foregroundColor(.white)
                    .cornerRadius(14)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    // MARK: Result

    private func resultView(photo: UIImage, sheet: UIImage) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Your photo (35 × 45 mm)").font(.headline)
                Image(uiImage: photo)
                    .resizable().scaledToFit()
                    .frame(height: 260)
                    .border(Color.gray.opacity(0.4))

                Text("Print sheet (15 × 20 cm)").font(.headline)
                Image(uiImage: sheet)
                    .resizable().scaledToFit()
                    .frame(height: 300)
                    .border(Color.gray.opacity(0.4))

                Button {
                    UIImageWriteToSavedPhotosAlbum(sheet, nil, nil, nil)
                    savedMessage = "Saved to Photos ✓"
                } label: {
                    Label("Save print sheet to Photos", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity).padding()
                        .background(Color.accentColor).foregroundColor(.white)
                        .cornerRadius(12)
                }

                ShareLink(item: Image(uiImage: sheet),
                          preview: SharePreview("Print sheet 15×20", image: Image(uiImage: sheet))) {
                    Label("Share / AirPrint sheet", systemImage: "printer")
                        .frame(maxWidth: .infinity).padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)
                }

                ShareLink(item: Image(uiImage: photo),
                          preview: SharePreview("ID photo 35×45", image: Image(uiImage: photo))) {
                    Label("Share single photo", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity).padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)
                }

                if let savedMessage {
                    Text(savedMessage).foregroundColor(.green)
                }

                Button("Retake photo") {
                    passportPhoto = nil
                    printSheet = nil
                    savedMessage = nil
                    showCamera = true
                }
                .padding(.top, 8)
            }
            .padding()
        }
    }

    // MARK: Processing

    private func process(_ image: UIImage) {
        isProcessing = true
        Task.detached(priority: .userInitiated) {
            do {
                let photo = try PhotoProcessor.makePassportPhoto(from: image)
                let sheet = PhotoProcessor.makePrintSheet(from: photo)
                await MainActor.run {
                    passportPhoto = photo
                    printSheet = sheet
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isProcessing = false
                }
            }
        }
    }
}
