import SwiftUI

struct OwlLassoOptions: View {
    @AppStorage(OwlLassoRule.key) private var rule: OwlLassoRule = .touching
    @AppStorage(OwlLassoShape.key) private var shape: OwlLassoShape = .free

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("选择范围").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            OwlLunaSegmentedPicker("选择范围", selection: $rule, options: OwlLassoRule.allCases) { option in
                Text(option == .touching ? "碰到就选" : "完全框住才选")
            }
            .accessibilityIdentifier("editor.tools.lasso.coverage")

            Text("框选形状").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            OwlLunaSegmentedPicker("框选形状", selection: $shape, options: OwlLassoShape.allCases) { option in
                Text(option == .rectangle ? "矩形" : "自由套索")
            }
            .accessibilityIdentifier("editor.tools.lasso.shape")
        }
        .padding(Space.x4)
        .frame(width: 304)
    }
}
