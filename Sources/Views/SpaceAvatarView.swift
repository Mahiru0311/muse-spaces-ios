import SwiftUI

/// 空间头像：用户自己导入的图片优先，没有就用笑脸 emoji。
/// 用在右上角头像按钮、菜单、空间列表、设置里——到处长一个样。
struct SpaceAvatarView: View {
    let space: Space
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let data = space.avatarImageData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(space.emoji)
                    .font(.system(size: size * 0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
