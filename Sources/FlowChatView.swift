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
    @FocusState private var searchFocused: Bool
    @ViewState private var modelSearch = ""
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
            if chat.choosingModel {
                modelList
            } else if chat.settings {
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
                tool("chevron.left",chat.choosingModel ? "返回设置" : "返回对话",chat.finishSettings)
                Text(chat.choosingModel ? "选择模型" : "AI 设置").font(.system(size:15,weight:.semibold))
                Spacer()
            } else {
                Image(systemName:"sparkles").font(.system(size:18,weight:.medium)).foregroundColor(purple)
                    .padding(.leading,5).padding(.trailing,5)
                Text("AI 流程图").font(.system(size:15,weight:.semibold))
                Spacer(minLength:2)
                tool("square.and.pencil","新建对话，保留画布上的图形",chat.newChat).disabled(chat.busy)
                tool("slider.horizontal.3","设置模型、思考强度和 API Key",chat.configure).disabled(chat.busy)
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
            Text(verbatim:chat.model+" · "+chat.effort.label)
            Button("模型与 API 设置…",action:chat.configure)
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

    private var listSource: String {
        if let items=chat.catalog, !items.isEmpty { return "账号模型 · \(items.count)" }
        return "常用模型"
    }

    private var modelList: some View {
        let query=modelSearch.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches=chat.availableModels.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }
        let custom=FlowModel.validID(query) && !matches.contains(where:{$0.id==query})
        return VStack(alignment:.leading,spacing:11) {
            TextField("搜索模型或输入完整模型 ID",text:$modelSearch)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .focused($searchFocused)
                .onSubmit {
                    if let exact=matches.first(where:{$0.id.caseInsensitiveCompare(query) == .orderedSame}) { chat.selectModel(exact.id) }
                    else if matches.count==1,let first=matches.first { chat.selectModel(first.id) }
                    else if matches.isEmpty && custom { chat.selectModel(query) }
                }
            HStack {
                Text(chat.provider.title).font(.system(size:12,weight:.medium))
                Spacer()
                Text(listSource).font(.system(size:11)).foregroundColor(.secondary)
            }
            if !chat.notice.isEmpty { notice }
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(matches) { entry in
                        Button { chat.selectModel(entry.id) } label: {
                            HStack(spacing:7) {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(verbatim:entry.id).font(.system(size:13,weight:.medium)).lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(entry.levels.map(\.label).joined(separator:" · "))
                                        .font(.system(size:11)).foregroundColor(.secondary)
                                }
                                Spacer(minLength:4)
                                if chat.model==entry.id { Image(systemName:"checkmark").foregroundColor(purple) }
                            }.padding(.horizontal,10).padding(.vertical,9)
                                .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                .background(chat.model==entry.id ? purple.opacity(0.09) : .clear,in:RoundedRectangle(cornerRadius:9))
                        }.buttonStyle(QuietButton()).help(entry.id)
                    }
                    if matches.isEmpty && !custom {
                        Text("没有匹配的模型。请检查输入的模型 ID。").font(.system(size:12))
                            .foregroundColor(.secondary).padding(.vertical,20)
                    }
                    if custom {
                        Button { chat.selectModel(query) } label: {
                            Label("使用自定义模型 "+query,systemImage:"plus.circle")
                                .lineLimit(2).frame(maxWidth:.infinity,alignment:.leading).padding(9)
                                .foregroundColor(purple).contentShape(Rectangle())
                        }.buttonStyle(QuietButton())
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            if chat.catalog?.isEmpty != false {
                footnote("返回设置，点「测试连接」可读取当前密钥下的对话模型。")
            }
        }.padding(16).onAppear { searchFocused=true }.onDisappear { modelSearch="" }
    }

    private func footnote(_ text:String) -> some View {
        Text(verbatim:text).font(.system(size:12)).foregroundColor(.secondary)
            .lineSpacing(3).fixedSize(horizontal:false,vertical:true)
    }

    private func options<Value:Hashable>(_ title:String,_ values:[Value],selected:Value,
                                          label:KeyPath<Value,String>,choose:@escaping (Value)->Void) -> some View {
        HStack(spacing:3) {
            ForEach(values,id:\.self) { value in
                let active=value==selected
                Button { choose(value) } label: {
                    Text(verbatim:value[keyPath:label])
                        .font(.system(size:12.5,weight:active ? .semibold : .medium)).lineLimit(1)
                        .minimumScaleFactor(0.88).frame(maxWidth:.infinity,minHeight:29)
                        .foregroundColor(active ? .white : .primary)
                        .background(active ? solid : .clear,in:RoundedRectangle(cornerRadius:7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuietButton())
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(3).background(Color.primary.opacity(dark ? 0.09 : 0.05),in:RoundedRectangle(cornerRadius:10))
         .accessibilityElement(children:.contain).accessibilityLabel(title)
    }

    @ViewBuilder private func checkResult(_ state:FlowCheck, hint:String) -> some View {
        switch state {
        case .idle: footnote(hint)
        case .working:
            HStack(spacing:7) {
                ProgressView().controlSize(.small)
                footnote("正在等待服务商响应…")
            }
        case .passed(let result):
            Label(result,systemImage:"checkmark.circle.fill")
                .foregroundColor(dark ? .mint : Color(red:0.04,green:0.47,blue:0.32))
                .font(.system(size:12,weight:.medium)).fixedSize(horizontal:false,vertical:true)
        case .failed(let problem):
            Label(problem,systemImage:"exclamationmark.triangle.fill").font(.system(size:12))
                .foregroundColor(.red).fixedSize(horizontal:false,vertical:true)
        }
    }

    private func testButton(_ label:String,_ state:FlowCheck,_ action:@escaping ()->Void) -> some View {
        Button {
            if state == .working { chat.cancelCheck() } else { action() }
        } label: {
            Text(state == .working ? "取消" : label).font(.system(size:12,weight:.medium))
                .frame(minWidth:54,minHeight:29).padding(.horizontal,8)
                .background(purple.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                .foregroundColor(purple).contentShape(Rectangle())
        }.buttonStyle(QuietButton()).fixedSize().disabled(chat.checking && state != .working)
    }

    private var credentials: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("API Key").fontWeight(.semibold)
                Spacer()
                Link(destination:chat.provider.keyURL) { Label("获取密钥",systemImage:"arrow.up.right") }.font(.system(size:12))
            }
            HStack(spacing:8) {
                SecureField(chat.saved ? "已保存，留空继续使用" : "粘贴 API Key",
                            text:Binding(get:{chat.secret},set:chat.editSecret))
                    .id(chat.provider.rawValue).focused($keyFocused).textFieldStyle(.roundedBorder)
                    .controlSize(.large).onSubmit { if !chat.checking { chat.testConnection() } }
                    .accessibilityLabel("API Key")
                testButton("测试连接",chat.connection,chat.testConnection)
            }
            checkResult(chat.connection,hint:"读取账号的模型列表，不发送对话或画稿。")
            Toggle("验证成功后保存到本机钥匙串",isOn:$chat.remember).toggleStyle(.checkbox).font(.system(size:12))
            if chat.saved {
                Button(chat.pendingRemoval ? "再次点击确认移除" : "移除已存密钥",action:chat.forgetKey)
                    .buttonStyle(.plain).foregroundColor(.red).font(.system(size:12)).disabled(chat.checking)
            }
            if !chat.notice.isEmpty { notice }
        }
    }

    private var modelOptions: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("模型").fontWeight(.semibold)
                Spacer()
                Text(listSource).font(.system(size:11)).foregroundColor(.secondary)
            }
            Button(action:chat.showModels) {
                HStack(spacing:8) {
                    Image(systemName:"cpu").foregroundColor(purple)
                    Text(verbatim:chat.model).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    Image(systemName:"chevron.up.chevron.down").font(.system(size:11,weight:.semibold)).foregroundColor(.secondary)
                }.padding(.horizontal,11).frame(height:36).contentShape(Rectangle())
                    .background(surface,in:RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).stroke(border))
            }.buttonStyle(QuietButton()).disabled(chat.checking).help("选择或搜索模型，也可以手动输入模型 ID")
            if chat.missingModel && !chat.verification.succeeded {
                footnote("列表中未找到当前模型，请重新选择或单独测试该模型。")
            }
            Text("思考强度").fontWeight(.semibold).padding(.top,4)
            let levels=chat.currentModel.levels
            if levels.count>1 {
                options("思考强度",levels,selected:chat.effort,label:\.label,choose:chat.selectEffort)
                    .disabled(chat.checking)
                footnote("强度越高，响应可能越慢，消耗的额度也可能越多。")
            } else {
                footnote("使用模型默认设置。客户端会省略思考强度参数。")
            }
            HStack(alignment:.center,spacing:10) {
                testButton("测试模型",chat.verification,chat.testModel)
                footnote("发送一条固定的 JSON 测试消息，可能产生少量 API 费用。")
            }.padding(.top,3)
            if chat.verification != .idle { checkResult(chat.verification,hint:"") }
        }
    }

    @ViewBuilder private var settings: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment:.leading,spacing:9) {
                    Text("服务商").fontWeight(.semibold)
                    options("服务商",FlowProvider.allCases,selected:chat.provider,label:\.title,choose:chat.choose)
                }
                credentials
                Divider()
                modelOptions
                Divider()
                VStack(alignment:.leading,spacing:7) {
                    Label("隐私与用量",systemImage:"hand.raised").fontWeight(.semibold)
                    footnote("发送对话时，所选平台会收到本条消息、同平台最近最多五轮对话和当前流程图的文字与结构。两项测试都不读取画稿或聊天记录。API 用量由服务商单独计费。")
                }
            }.padding(18)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .onAppear { if !chat.saved { keyFocused=true } }
        Button(action:chat.finishSettings) {
            Text("完成并返回对话").font(.system(size:14,weight:.medium)).frame(maxWidth:.infinity).frame(height:39)
                .foregroundColor(.white).background(solid,in:RoundedRectangle(cornerRadius:11))
        }.buttonStyle(.plain).disabled(chat.checking).padding(.horizontal,18).padding(.bottom,15).padding(.top,8)
    }
}
