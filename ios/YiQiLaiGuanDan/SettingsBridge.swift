import SwiftUI
import WebKit
import UIKit

/// 网页设置与原生设置页之间的桥。
///
/// 网页端设置状态分布：
/// - 背景音乐 / 音效与人物语音：AudioSys 内存状态，反映在
///   #setBgmBtn / #setSfxBtn 的 aria-pressed 上；
/// - 显示帧率 / 震动反馈：localStorage `guandan.prefs.v1` {fps, vib}；
/// - 出牌按钮与闹钟大小：#setActScale 滑杆（70–130），
///   localStorage `guandan.actbar.v1`。
///
/// 注入的 JS 在捕获阶段拦截网页「设置」按钮（#btnGameSettings /
/// #btnHomeSettings），不再显示网页设置弹窗，而是把当前状态发给
/// 原生层弹出液态玻璃设置页。原生开关/滑杆变动时回调
/// `__nativeApplySetting`，由 JS 模拟点击网页原有开关、驱动滑杆
/// input/change 事件，游戏逻辑与持久化完全走网页原有路径，
/// 因此关闭原生页后设置立即生效。
final class GameSettingsBridge: NSObject, ObservableObject, WKScriptMessageHandler {
    @Published var presented = false
    @Published var bgm = true
    @Published var sfx = true
    @Published var fps = false
    @Published var vib = true
    @Published var scale: Double = 100

    weak var webView: WKWebView?

    static let handlerName = "nativeSettings"

    static let hookScript = """
    (function(){
      if (window.__nativeSettingsHook) return;
      window.__nativeSettingsHook = true;
      var cache = {};
      function pressed(id){
        var e = document.getElementById(id);
        return e ? e.getAttribute('aria-pressed') === 'true' : false;
      }
      function state(){
        var fps = false, vib = true;
        try {
          var d = JSON.parse(localStorage.getItem('guandan.prefs.v1') || 'null');
          if (d) { fps = !!d.fps; vib = d.vib !== false; }
        } catch(e) {}
        if ('fps' in cache) fps = cache.fps;
        if ('vib' in cache) vib = cache.vib;
        var rng = document.getElementById('setActScale');
        return {
          bgm: pressed('setBgmBtn'),
          sfx: pressed('setSfxBtn'),
          fps: fps,
          vib: vib,
          scale: rng ? (parseFloat(rng.value) || 100) : 100
        };
      }
      document.addEventListener('click', function(e){
        var b = (e.target && e.target.closest)
          ? e.target.closest('#btnGameSettings,#btnHomeSettings') : null;
        if (!b) return;
        e.preventDefault();
        e.stopPropagation();
        e.stopImmediatePropagation();
        if (window.webkit && webkit.messageHandlers && webkit.messageHandlers.nativeSettings) {
          webkit.messageHandlers.nativeSettings.postMessage(state());
        }
      }, true);
      window.__nativeApplySetting = function(key, value){
        if (key === 'scale') {
          var rng = document.getElementById('setActScale');
          if (!rng) return;
          rng.value = String(Math.round(value));
          rng.dispatchEvent(new Event('input', {bubbles: true}));
          rng.dispatchEvent(new Event('change', {bubbles: true}));
          return;
        }
        var map = {bgm:'setBgmBtn', sfx:'setSfxBtn', fps:'setFpsBtn', vib:'setVibBtn'};
        var id = map[key];
        if (!id) return;
        var el = document.getElementById(id);
        if (!el) return;
        var cur = (key === 'fps' || key === 'vib') ? state()[key] : pressed(id);
        if (cur !== !!value) el.click();
        cache[key] = !!value;
      };
    })();
    """

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName,
              let dict = message.body as? [String: Any] else { return }
        DispatchQueue.main.async {
            self.bgm = dict["bgm"] as? Bool ?? true
            self.sfx = dict["sfx"] as? Bool ?? true
            self.fps = dict["fps"] as? Bool ?? false
            self.vib = dict["vib"] as? Bool ?? true
            self.scale = min(130, max(70, dict["scale"] as? Double ?? 100))
            // 打开动画：遮罩平滑淡入，面板弹性缩放+上浮（spring
            // 带轻微回弹），与关闭动画成对。
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
                self.presented = true
            }
            self.haptic()
        }
    }

    func apply(_ key: String, _ value: Bool) {
        webView?.evaluateJavaScript(
            "window.__nativeApplySetting && window.__nativeApplySetting('\(key)', \(value ? "true" : "false"))",
            completionHandler: nil)
    }

    func applyScale(_ value: Double) {
        webView?.evaluateJavaScript(
            "window.__nativeApplySetting && window.__nativeApplySetting('scale', \(Int(value.rounded())))",
            completionHandler: nil)
    }

    func haptic() {
        guard vib else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
