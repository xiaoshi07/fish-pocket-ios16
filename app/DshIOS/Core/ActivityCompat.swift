import ActivityKit

/// iOS 16.1 兼容的 Live Activity 操作：`ActivityContent` 与 `AlertConfiguration` 都是 iOS 16.2 才有的 API。
/// 部署目标是 iOS 16.1，16.1 上用旧的 `contentState:` / `update(using:)` / `end(using:)`。

@available(iOS 16.1, *)
func dshActivityRequest<A: ActivityAttributes>(attributes: A, state: A.ContentState) throws -> Activity<A> {
    if #available(iOS 16.2, *) {
        return try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
    }
    return try Activity.request(attributes: attributes, contentState: state, pushType: nil)
}

@available(iOS 16.1, *)
func dshActivityUpdate<A: ActivityAttributes>(_ activity: Activity<A>, state: A.ContentState) async {
    if #available(iOS 16.2, *) {
        await activity.update(ActivityContent(state: state, staleDate: nil))
    } else {
        await activity.update(using: state)
    }
}

@available(iOS 16.1, *)
func dshActivityEnd<A: ActivityAttributes>(_ activity: Activity<A>, state: A.ContentState, dismissalPolicy: ActivityUIDismissalPolicy) async {
    if #available(iOS 16.2, *) {
        await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: dismissalPolicy)
    } else {
        await activity.end(using: state, dismissalPolicy: dismissalPolicy)
    }
}

@available(iOS 16.1, *)
func dshActivityEndDismiss<A: ActivityAttributes>(_ activity: Activity<A>, dismissalPolicy: ActivityUIDismissalPolicy) async {
    if #available(iOS 16.2, *) {
        await activity.end(nil, dismissalPolicy: dismissalPolicy)
    } else {
        await activity.end(using: nil, dismissalPolicy: dismissalPolicy)
    }
}
