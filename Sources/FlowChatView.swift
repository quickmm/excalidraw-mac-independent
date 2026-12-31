import SwiftUI

// The standalone Command Line Tools provide the State wrapper but not SwiftUIMacros.
private typealias ViewState<Value> = SwiftUI.State<Value>

private struct QuietButton: ButtonStyle {
    @ViewState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius:7).fill(Color.primary.opacity(configuration.isPressed ? 0.10 : hovered ? 0.055 : 0)))
            .onHover { hovered=$0 }
    }
}

struct FlowChatView: View {
    @ObservedObject var chat: FlowPanel
    @Environment(\.colorScheme) private var scheme
    @ViewState private var inputHeight: CGFloat = 54
    @FocusState private var keyFocused: Bool
    private var dark: Bool { scheme == .dark }
    private var purple: Color { dark ? Color(red:0.71,green:0.65,blue:1) : Color(red:0.37,green:0.28,blue:0.78) }
    private let solid = Color(red:0.40,green:0.32,blue:0.85)
    private var background: Color { dark ? Color(white:0.125) : Color(white:0.992) }
    private var surface: Color { dark ? Color(white:0.17) : .white }
    private var border: Color { Color.primary.opacity(dark ? 0.13 : 0.09) }
    private var canSend: Bool { !chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing:0) {
            header
            if chat.settings {
                settings
            } else {
                context
                transcript
                if !chat.notice.isEmpty { notice.padding(.horizontal,16).padding(.top,6) }
                composer
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .background(background)
        .overlay(alignment:.leading) { Rectangle().fill(border).frame(width:1) }
        .tint(purple)
    }

    private func tool(_ icon:String, _ title:String, _ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:14,weight:.medium))
                .foregroundColor(.secondary).frame(width:29,height:29).contentShape(Rectangle())
        }
        .buttonStyle(QuietButton()).help(title).accessibilityLabel(title)
    }

    private var header: some View {
        HStack(spacing:3) {
            if chat.settings {
                tool("chevron.left","返回对话",chat.finishSettings)
                Text("AI 设置").font(.system(size:15,weight:.semibold))
                Spacer()
            } else {
                Image(systemName:"sparkles").font(.system(size:18,weight:.medium)).foregroundColor(purple)
                    .padding(.leading,5).padding(.trailing,5)
                Text("AI 流程图").font(.system(size:15,weight:.semibold))
                Spacer(minLength:2)
                tool("square.and.pencil","新建对话，保留画布上的图形",chat.newChat).disabled(chat.busy)
                tool("slider.horizontal.3","设置服务商和 API Key",chat.configure).disabled(chat.busy)
            }
            tool("xmark","收起对话  ⇧⌘F",chat.dismiss).disabled(chat.applying)
        }
        .padding(.horizontal,12).frame(height:54)
        .overlay(alignment:.bottom) { Rectangle().fill(border).frame(height:1) }
    }

    private var context: some View {
        HStack(spacing:4) {
            if let info=chat.target {
                Button(action:chat.locate) {
                    HStack(spacing:5) {
                        Image(systemName:"scope").foregroundColor(purple)
                        Text(verbatim:info.title).lineLimit(1).truncationMode(.tail)
                        if !info.selection.isEmpty {
                            Text("已选 \(info.selection.count)").font(.system(size:11)).foregroundColor(purple)
                        }
                    }.padding(.vertical,5).padding(.horizontal,4).contentShape(Rectangle())
                }.buttonStyle(QuietButton()).help("在画布上定位当前流程图")
            } else {
                Label("新流程图",systemImage:"rectangle.badge.plus").padding(.leading,4).foregroundColor(.secondary)
            }
            Spacer(minLength:0)
            Button(action:chat.useSelection) {
                Label("编辑选中",systemImage:"rectangle.dashed")
                    .padding(.vertical,5).padding(.horizontal,5).foregroundColor(purple).contentShape(Rectangle())
            }.buttonStyle(QuietButton()).fixedSize()
                .help("选中一个 AI 节点或框选完整的旧流程图，再点这里")
        }
        .font(.system(size:12,weight:.medium)).disabled(chat.busy)
        .padding(.horizontal,12).frame(height:39)
        .background(purple.opacity(0.045))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:19) {
                    if chat.messages.isEmpty { welcome }
                    ForEach(chat.messages) { item in exchange(item) }
                    Color.clear.frame(height:1).id("bottom")
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.horizontal,17).padding(.top,18)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .onChange(of:chat.scrollID) { _ in
                DispatchQueue.main.async { proxy.scrollTo("bottom",anchor:.bottom) }
            }
            .onAppear {
                if !chat.messages.isEmpty { DispatchQueue.main.async { proxy.scrollTo("bottom",anchor:.bottom) } }
            }
        }
    }

    private var welcome: some View {
        VStack(alignment:.leading,spacing:0) {
            Image(systemName:"bubble.left.and.bubble.right")
                .font(.system(size:24,weight:.medium)).foregroundColor(purple)
                .frame(width:50,height:50)
                .background(purple.opacity(0.09),in:RoundedRectangle(cornerRadius:15))
                .padding(.top,13).padding(.bottom,16)
            Text(chat.target==nil ? "想画什么流程？" : "这里想怎么改？")
                .font(.system(size:21,weight:.semibold)).padding(.bottom,9)
            Text(chat.target==nil ? "描述你的想法，我会在左边画出来。也可以框选已有流程图，点「编辑选中」接着改。" :
                                    "我会接着修改左边这张图。也可以先选中一个节点，再告诉我怎么改。")
                .font(.system(size:13)).lineSpacing(4).foregroundColor(.secondary)
                .fixedSize(horizontal:false,vertical:true)
            VStack(spacing:8) {
                if chat.target==nil {
                    suggestion("person.crop.circle.badge.checkmark","画一张请假审批流程图","画一张请假审批流程图，包括员工提交、主管审批和人事备案。")
                    suggestion("shippingbox","梳理订单退款步骤","画一个订单退款流程，区分未发货和已发货两种情况，最后通知顾客。")
                    suggestion("lock.open","设计登录与找回密码流程","画出用户登录流程，密码错误时可以重试或通过验证码找回密码。")
                } else {
                    suggestion("arrow.triangle.branch","补充异常分支","请加一个异常处理分支，并标清返回哪一步。")
                    suggestion("textformat.size.smaller","精简节点文案","请精简各个节点的文字，保留现在的步骤和分支。")
                    suggestion("bubble.left","帮我检查流程","请帮我检查流程中可能遗漏的情况，先告诉我建议，暂时不要改图。")
                }
            }.padding(.top,21)
            if !chat.configured {
                Button(action:chat.configure) {
                    Label("连接 ChatGPT 或 DeepSeek",systemImage:"key").font(.system(size:12,weight:.medium))
                        .foregroundColor(purple).padding(.vertical,7).padding(.horizontal,4)
                }.buttonStyle(QuietButton()).padding(.top,10)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func suggestion(_ icon:String, _ title:String, _ content:String) -> some View {
        Button {
            chat.draft=content
            chat.focus()
        } label: {
            HStack(spacing:10) {
                Image(systemName:icon).foregroundColor(purple).frame(width:18)
                Text(title).font(.system(size:13)).lineLimit(1)
                Spacer()
                Image(systemName:"arrow.up.left").foregroundColor(.secondary).font(.system(size:11))
            }.padding(.horizontal,12).frame(height:43).contentShape(Rectangle())
        }
        .buttonStyle(QuietButton())
        .background(surface,in:RoundedRectangle(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).stroke(border))
    }

    private func exchange(_ item: FlowExchange) -> some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:0) {
                Spacer(minLength:32)
                Text(verbatim:item.prompt)
                    .font(.system(size:14)).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal,13).padding(.vertical,10)
                    .background(purple.opacity(dark ? 0.19 : 0.095),in:RoundedRectangle(cornerRadius:15))
            }
            HStack(alignment:.top,spacing:9) {
                Image(systemName:"sparkles")
                    .font(.system(size:14,weight:.medium)).foregroundColor(purple)
                    .frame(width:25,height:25).background(purple.opacity(0.09),in:Circle())
                VStack(alignment:.leading,spacing:7) {
                    Text(item.provider == .openAI ? "ChatGPT" : "DeepSeek")
                        .font(.system(size:12,weight:.semibold)).foregroundColor(.secondary).padding(.top,4)
                    if item.reply.isEmpty {
                        HStack(spacing:7) {
                            ProgressView().controlSize(.small)
                            Text(chat.applying ? "正在更新画布…" : "正在思考…")
                                .font(.system(size:13)).foregroundColor(.secondary)
                        }
                    } else {
                        Text(verbatim:item.reply).textSelection(.enabled)
                            .font(.system(size:14)).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                        if item.failed && chat.messages.last?.id==item.id {
                            HStack(spacing:14) {
                                Button(action:chat.retry) { Label("重试",systemImage:"arrow.clockwise") }
                                Button("修改消息") { chat.draft=item.prompt; chat.focus() }
                            }.buttonStyle(.plain).foregroundColor(purple).font(.system(size:12,weight:.medium))
                        }
                        if item.count>0 { receipt(item) }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }

    private func receipt(_ item: FlowExchange) -> some View {
        HStack(spacing:5) {
            if item.undone {
                Label("已撤销这次修改",systemImage:"arrow.uturn.backward")
            } else {
                Image(systemName:"checkmark.circle.fill").foregroundColor(dark ? .mint : Color(red:0.06,green:0.55,blue:0.37))
                Text((item.revised ? "已更新" : "已绘制") + " · \(item.count) 个节点")
                if chat.undoID==item.id.uuidString {
                    Spacer(minLength:0)
                    Button(action:chat.undoEdit) {
                        Label("撤销",systemImage:"arrow.uturn.backward").foregroundColor(purple)
                            .padding(.horizontal,4).padding(.vertical,3)
                    }.buttonStyle(QuietButton()).disabled(chat.busy)
                }
            }
        }.font(.system(size:12)).foregroundColor(.secondary)
            .padding(.top,2).frame(minHeight:23,alignment:.leading)
    }

    private var notice: some View {
        HStack(alignment:.top,spacing:7) {
            Image(systemName:"info.circle").foregroundColor(purple)
            Text(verbatim:chat.notice).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading).lineSpacing(2)
            Button { chat.notice="" } label: { Image(systemName:"xmark").font(.system(size:10)) }
                .buttonStyle(.plain).help("关闭提示")
        }.font(.system(size:12)).padding(10)
            .background(purple.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
    }

    private var providerMenu: some View {
        Menu {
            ForEach(FlowProvider.allCases,id:\.rawValue) { value in
                Button { chat.choose(value) } label: {
                    if chat.provider==value { Label(value.title,systemImage:"checkmark") }
                    else { Text(value.title) }
                }
            }
            Divider()
            Button("API 设置…",action:chat.configure)
        } label: {
            HStack(spacing:5) {
                Text(chat.provider == .openAI ? "ChatGPT" : "DeepSeek").fontWeight(.medium)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold))
            }.frame(height:26)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(chat.busy).help("选择 AI 服务商")
    }

    private var composer: some View {
        VStack(spacing:8) {
            VStack(alignment:.leading,spacing:6) {
                ZStack(alignment:.topLeading) {
                    if chat.draft.isEmpty {
                        Text(chat.target == nil ? "描述想画的流程…" : "告诉我接下来怎么改…")
                            .font(.system(size:14)).foregroundColor(.secondary).padding(.top,5).padding(.leading,2)
                            .allowsHitTesting(false)
                    }
                    FlowInputView(chat:chat,height:$inputHeight).frame(height:inputHeight)
                }
                HStack(spacing:12) {
                    providerMenu
                    Menu {
                        Button("纵向布局") { chat.direction="TB" }
                        Button("横向布局") { chat.direction="LR" }
                    } label: {
                        Label(chat.direction=="TB" ? "纵向" : "横向",systemImage:chat.direction=="TB" ? "arrow.down" : "arrow.right")
                            .frame(height:26)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .disabled(chat.busy).help("下次绘图的布局方向")
                    Spacer(minLength:0)
                    Button {
                        if chat.busy { chat.stop() } else { chat.send() }
                    } label: {
                        Image(systemName:chat.busy ? "stop.fill" : "arrow.up")
                            .font(.system(size:chat.busy ? 12 : 16,weight:.bold))
                            .foregroundColor(canSend || chat.busy ? .white : .secondary).frame(width:32,height:32)
                            .background(canSend || chat.busy ? solid : Color.primary.opacity(0.08),in:Circle())
                    }.buttonStyle(.plain).disabled(chat.applying || (!chat.busy && !canSend))
                        .accessibilityLabel(chat.busy ? "停止" : "发送").help(chat.busy ? "停止生成" : "发送  ↩")
                }.font(.system(size:12)).foregroundColor(.secondary)
            }
            .padding(.horizontal,11).padding(.top,8).padding(.bottom,9)
            .background(surface,in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).stroke(canSend ? purple.opacity(0.45) : Color.primary.opacity(0.16)))
            .shadow(color:.black.opacity(0.04),radius:6,y:2)
            Text("发送对话与当前流程图  ·  ↩ 发送  ⇧↩ 换行").font(.system(size:11)).foregroundColor(.secondary)
                .help("发送时会将消息、最近对话和当前流程图的文字与连线发给所选服务商。")
        }.padding(.horizontal,14).padding(.bottom,12).padding(.top,10)
    }

    @ViewBuilder private var settings: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                Text("服务商").fontWeight(.semibold)
                Picker("服务商",selection:Binding(get:{chat.provider},set:chat.choose)) {
                    ForEach(FlowProvider.allCases,id:\.rawValue) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                HStack {
                    Text("API Key").fontWeight(.semibold)
                    Spacer()
                    Link(destination:chat.provider.keyURL) { Label("获取密钥",systemImage:"arrow.up.right") }.font(.system(size:12))
                }.padding(.top,4)
                SecureField(chat.saved ? "密钥已保存，留空继续使用" : "粘贴对应平台的 API Key",text:$chat.secret)
                    .id(chat.provider.rawValue).focused($keyFocused).textFieldStyle(.roundedBorder)
                    .controlSize(.large).onSubmit(chat.finishSettings)
                Toggle("请求成功后保存到本机钥匙串",isOn:$chat.remember).toggleStyle(.checkbox).font(.system(size:12))
                if chat.saved {
                    Button(chat.pendingRemoval ? "再次点击确认移除" : "移除已存密钥",action:chat.forgetKey)
                        .buttonStyle(.plain).foregroundColor(.red).font(.system(size:12))
                }
                Text("模型（可选）").fontWeight(.semibold).padding(.top,5)
                TextField(chat.provider.defaultModel,text:$chat.model)
                    .textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(chat.finishSettings)
                Text("留空使用 \(chat.provider.defaultModel)。API 用量由所选服务商单独计费。")
                    .lineSpacing(3).font(.system(size:12)).foregroundColor(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                Divider()
                Label("发送哪些内容",systemImage:"hand.raised").fontWeight(.semibold)
                Text("只有你发送消息时，所选平台才会收到消息、在该平台最近的五轮对话，以及当前流程图的标题、节点、选中状态和连线。其他画稿内容与图片不会发送。对话记录只保留到关闭画稿窗口。")
                    .font(.system(size:12)).foregroundColor(.secondary).lineSpacing(4)
                    .fixedSize(horizontal:false,vertical:true)
                if !chat.notice.isEmpty { notice }
            }.padding(19)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .onAppear { if !chat.saved { keyFocused=true } }
        Button(action:chat.finishSettings) {
            Text("返回对话").font(.system(size:14,weight:.medium)).frame(maxWidth:.infinity).frame(height:39)
                .foregroundColor(.white).background(solid,in:RoundedRectangle(cornerRadius:11))
        }.buttonStyle(.plain).padding(.horizontal,18).padding(.bottom,15).padding(.top,8)
    }
}
