// LanLobbyView.swift
// 局域网联机大厅（v2.1.0）：建房/发现加入/输 IP 加入/座位准备/
// AI 补位/联机自测。深蓝金边风格与牌桌一致（不用液态玻璃）。

import SwiftUI
import UIKit

struct LanLobbyView: View {
    @ObservedObject var vm: GameViewModel
    @ObservedObject var lan: LanManager

    init(vm: GameViewModel) {
        _vm = ObservedObject(wrappedValue: vm)
        _lan = ObservedObject(wrappedValue: vm.lan)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    header
                    nicknameRow
                    if lan.state == .idle {
                        idleContent
                    } else {
                        roomContent
                    }
                    if !lan.statusText.isEmpty {
                        Text(lan.statusText)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.cream.opacity(0.9))
                            .multilineTextAlignment(.center)
                    }
                    if lan.errorText.contains("本地网络") {
                        Button {
                            if let url = URL(string:
                                UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text("打开系统设置开启本地网络")
                                .font(.system(size: 15, weight: .black,
                                              design: .rounded))
                                .padding(.horizontal, 22)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(NavyGoldButtonStyle(prominent: true))
                    }
                    if !lan.errorText.isEmpty {
                        Text(lan.errorText)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.55,
                                                   blue: 0.45))
                            .multilineTextAlignment(.center)
                    }
                    selfTestSection
                }
                .padding(22)
            }
            .frame(maxWidth: 640)
            .background(
                LinearGradient(colors: [Theme.navyLight, Theme.navyDeep],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Theme.goldBorder, lineWidth: 1.8))
            .shadow(color: .black.opacity(0.6), radius: 22, y: 10)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("局域网联机")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.goldGradient)
                Text("同一 WiFi 建房，朋友自动发现加入 · 不满 4 人 AI 补位")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.cream.opacity(0.8))
            }
            Spacer()
            Button {
                SoundManager.shared.click()
                lan.closeLobby()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.goldLight.opacity(0.9))
            }
        }
    }

    private var nicknameRow: some View {
        HStack(spacing: 10) {
            Text("昵称")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.goldLight)
            TextField("输入昵称", text: $lan.nickname)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.cream)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.gold.opacity(0.5), lineWidth: 1))
                .disabled(lan.state != .idle)
            if lan.state == .hosting {
                modePicker
            }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 6) {
            modeChip("快速一局", .quick)
            modeChip("完整对局", .full)
        }
    }

    private func modeChip(_ title: String, _ m: GameMode) -> some View {
        Button {
            SoundManager.shared.click()
            lan.setMode(m)
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .buttonStyle(NavyGoldButtonStyle(prominent: lan.mode == m))
    }

    // MARK: 未建房：创建 / 发现列表 / 输 IP

    private var idleContent: some View {
        VStack(spacing: 14) {
            Button {
                SoundManager.shared.click()
                SoundManager.shared.haptic()
                lan.createRoom()
            } label: {
                Text("创建房间（我是房主）")
                    .font(.system(size: 19, weight: .black, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .buttonStyle(NavyGoldButtonStyle(prominent: true))

            VStack(alignment: .leading, spacing: 8) {
                Text("附近房间（自动发现）")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.goldLight)
                if lan.rooms.isEmpty {
                    Text("正在搜索…朋友建房后会出现在这里。首次使用请允许「本地网络」权限。")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.cream.opacity(0.75))
                } else {
                    ForEach(lan.rooms) { room in
                        Button {
                            SoundManager.shared.click()
                            lan.join(room: room)
                        } label: {
                            HStack {
                                Image(systemName: "wifi")
                                Text(room.name)
                                    .font(.system(size: 16, weight: .bold))
                                Spacer()
                                Text("加入")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(NavyGoldButtonStyle())
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("输主机 IP:端口加入", text: $lan.manualIP)
                    .textFieldStyle(.plain)
                    .keyboardType(.numbersAndPunctuation)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.cream)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.35),
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Theme.gold.opacity(0.5), lineWidth: 1))
                Button {
                    SoundManager.shared.click()
                    lan.joinManual()
                } label: {
                    Text("加入")
                        .font(.system(size: 15, weight: .bold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                }
                .buttonStyle(NavyGoldButtonStyle())
            }
        }
    }

    // MARK: 房间内：座位 + 准备/开始/离开

    private var roomContent: some View {
        VStack(spacing: 14) {
            if lan.isHost && !lan.hostAddress.isEmpty {
                Text("主机地址 \(lan.hostAddress)（朋友发现不到时输这个加入）")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.cream.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            if lan.state == .guest {
                Text("模式：\(lan.mode == .quick ? "快速一局" : "完整对局")")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.cream.opacity(0.85))
            }
            HStack(spacing: 12) {
                ForEach(lan.seats, id: \.seat) { seat in
                    seatCard(seat)
                }
            }
            HStack(spacing: 12) {
                Button {
                    SoundManager.shared.click()
                    lan.leaveRoom()
                } label: {
                    Text(lan.isHost ? "解散房间" : "离开房间")
                        .font(.system(size: 16, weight: .bold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 11)
                }
                .buttonStyle(NavyGoldButtonStyle())

                if lan.isHost {
                    Button {
                        SoundManager.shared.click()
                        SoundManager.shared.haptic()
                        lan.hostStartGame()
                    } label: {
                        Text(lan.allGuestsReady
                             ? "开始游戏（\(lan.humanCount) 人 + AI 补位）"
                             : "等朋友准备…")
                            .font(.system(size: 17, weight: .black,
                                          design: .rounded))
                            .padding(.horizontal, 26)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(NavyGoldButtonStyle(prominent: true))
                    .disabled(!lan.allGuestsReady || lan.inGame)
                    .opacity(lan.allGuestsReady && !lan.inGame ? 1 : 0.55)
                } else {
                    Button {
                        SoundManager.shared.click()
                        SoundManager.shared.haptic()
                        lan.toggleReady()
                    } label: {
                        Text(lan.myReady ? "已准备 ✓" : "准备")
                            .font(.system(size: 17, weight: .black,
                                          design: .rounded))
                            .padding(.horizontal, 34)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(NavyGoldButtonStyle(
                        prominent: !lan.myReady))
                    .disabled(lan.inGame)
                }
            }
            if lan.isHost {
                Text("一个人也能直接开始：空位 AI 补位，验证主机全流程。")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.cream.opacity(0.7))
            }
        }
    }

    private func seatCard(_ seat: NetSeatInfo) -> some View {
        let isMe = seat.seat == lan.mySeat
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.35))
                    .frame(width: 56, height: 56)
                    .overlay(Circle().strokeBorder(
                        isMe ? Theme.gold : Theme.gold.opacity(0.45),
                        lineWidth: isMe ? 2.2 : 1.2))
                if seat.human, let img = AvatarImage.image(seat.avatar) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(Circle())
                } else {
                    Image(systemName: seat.human ? "person.fill" : "cpu")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.goldLight.opacity(0.9))
                }
            }
            Text(seat.human ? seat.nickname : "AI 补位")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.cream)
                .lineLimit(1)
            Text(seat.seat == 0 ? "房主"
                 : !seat.human ? "电脑"
                 : !seat.online ? "掉线托管"
                 : seat.ready ? "已准备" : "未准备")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(seat.ready || seat.seat == 0
                                 ? Color(red: 0.55, green: 0.95, blue: 0.6)
                                 : Theme.cream.opacity(0.65))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.28),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(isMe ? Theme.gold.opacity(0.8)
                               : Theme.gold.opacity(0.25),
                          lineWidth: isMe ? 1.6 : 1))
    }

    // MARK: 联机自测

    private var selfTestSection: some View {
        VStack(spacing: 8) {
            Divider().overlay(Theme.gold.opacity(0.35))
            HStack(spacing: 10) {
                Button {
                    SoundManager.shared.click()
                    lan.runSelfTest()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                        Text(lan.selfTestRunning ? "自测中…" : "联机自测")
                    }
                    .font(.system(size: 15, weight: .bold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                }
                .buttonStyle(NavyGoldButtonStyle())
                .disabled(lan.selfTestRunning)
                .opacity(lan.selfTestRunning ? 0.55 : 1)
                Text("一台手机验协议：3 个虚拟客户端回环加入自动打一局")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.cream.opacity(0.75))
                Spacer()
            }
            if !lan.selfTestLines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lan.selfTestLines.enumerated()),
                            id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Theme.cream.opacity(0.92))
                            .frame(maxWidth: .infinity,
                                   alignment: .leading)
                    }
                }
                .padding(12)
                .background(Color.black.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}
