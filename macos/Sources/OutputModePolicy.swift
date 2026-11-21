import Foundation

/// Chọn chế độ xuất chữ cho client đang focus.
///
/// `Replace` cần surrounding text để xác minh vùng cần xoá. Có client không
/// cung cấp (Google Docs: canvas + hidden editable, `selectedRange` trả
/// `NSNotFound`), khi đó planner fail-safe và adapter nhả phím thô — người dùng
/// thấy chữ ra không dấu. Với client như vậy phải dùng `Preedit` (composition),
/// đường chuẩn của IMK và cũng là đường mọi IME CJK dùng trong trình duyệt.
///
/// Tách khỏi controller để test headless được (self-test không dựng IMKServer).
enum OutputModePolicy {
    /// 0 = PREEDIT (marked text, có gạch chân).
    static let preedit: UInt32 = 0
    /// 1 = REPLACE (commit thẳng, không gạch chân).
    static let replace: UInt32 = 1

    /// - Parameters:
    ///   - profile: `AppProfile.output_mode` (0 = app không đặt, 1 = preedit, 2 = replace).
    ///   - global: cấu hình toàn cục (0 = preedit, 1 = replace).
    ///   - surroundingAvailable: client có trả `selectedRange` hợp lệ không.
    ///   - preeditFallback: có tự chuyển Preedit khi client không có surrounding không.
    ///     Tắt thì dùng profile/global (thường là Replace) — chữ có thể ra thô nếu
    ///     app không xác minh được vùng xoá.
    /// - Returns: mode truyền cho `vfk_set_output_mode`.
    /// Client có giữ nổi cả từ đang soạn trong surrounding text không.
    ///
    /// Google Docs trả `selectedRange` hợp lệ nhưng cửa sổ surrounding chỉ **1
    /// ký tự**, nên `appBefore` luôn ngắn hơn `beforeDisplay` và `check_replace`
    /// không bao giờ khớp → Replace fail-safe, chữ ra thô. Ô nhập thật thì
    /// `appBefore` dài ít nhất bằng từ đang gõ, nên điều kiện này không bắt nhầm.
    static func windowTooSmall(beforeDisplay: String, appBefore: String) -> Bool {
        !beforeDisplay.isEmpty && appBefore.utf16.count < beforeDisplay.utf16.count
    }

    static func mode(profile: UInt32, global: UInt32, surroundingAvailable: Bool,
                     preeditFallback: Bool = true) -> UInt32 {
        // Không có surrounding thì Replace không thể xác minh: mặc định Preedit,
        // kể cả khi app profile đòi Replace.
        if !surroundingAvailable && preeditFallback { return preedit }
        switch profile {
        case 1: return preedit
        case 2: return replace
        default: return global
        }
    }
}
