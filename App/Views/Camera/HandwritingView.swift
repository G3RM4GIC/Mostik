import PencilKit
import SwiftUI
import UIKit

/// Write with a finger or Apple Pencil and translate the text.
/// Useful for copying signs in a script that is not on the keyboard.
struct HandwritingView: View {
    @Environment(AppModel.self) private var model
    let translator: CameraTranslator
    @State private var drawing = PKDrawing()

    var body: some View {
        VStack(spacing: 12) {
            DrawingCanvas(drawing: $drawing)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.quaternary) }
                .overlay {
                    if drawing.strokes.isEmpty {
                        Text("Write here in block letters")
                            .font(.title3)
                            .foregroundStyle(Color.black.opacity(0.45))
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 12)
                .accessibilityLabel(Text("Writing area"))

            if translator.isWorking {
                ProgressView()
            } else if let problem = translator.problem {
                ProblemLabel(message: problem).padding(.horizontal, 12)
            }
            ForEach(translator.blocks) { block in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: block.text).foregroundStyle(Theme.original).textDirection(of: model.session.second)
                    if let translation = block.translation {
                        Text(verbatim: translation)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Theme.translation)
                            .textDirection(of: model.session.first)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 12) {
                Button {
                    drawing = PKDrawing()
                    translator.clear()
                } label: {
                    Label("Clear", systemImage: "eraser").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button(action: read) {
                    Label("Translate", systemImage: "character.bubble").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .disabled(drawing.strokes.isEmpty)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func read() {
        // Some space around the writing helps the recognition.
        let area = drawing.bounds.insetBy(dx: -40, dy: -40)
        var picture = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            picture = drawing.image(from: area, scale: 3)       // Black ink, also in dark mode.
        }
        translator.read(picture, from: model.session.second, to: model.session.first)
    }
}

private struct DrawingCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .black, width: 6)
        canvas.backgroundColor = .clear
        canvas.overrideUserInterfaceStyle = .light          // Otherwise black ink turns white in dark mode.
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if canvas.drawing != drawing { canvas.drawing = drawing }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: DrawingCanvas

        init(_ parent: DrawingCanvas) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            if parent.drawing != canvasView.drawing { parent.drawing = canvasView.drawing }
        }
    }
}
