object LayaTriageForm: TLayaTriageForm
  Left = 0
  Top = 0
  Caption = '理赔分诊台 · 逐条判读与人机对账（VCL）'
  ClientHeight = 900
  ClientWidth = 1200
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  OnResize = FormResize
  PixelsPerInch = 96
  TextHeight = 21
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1200
    Height = 104
    Align = alTop
    BevelOuter = bvNone
    Color = clWhite
    ParentBackground = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 16
      Top = 8
      Width = 420
      Height = 33
      Caption = '理赔分诊台  (逐条判 · 人机对账)'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -25
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
    end
    object lblPurpose: TLabel
      Left = 16
      Top = 48
      Width = 1160
      Height = 21
      Caption = 
        '用途：30 张待处理案件一张一张过，你在【查勘】【直赔】【转专家】之间拍板；右边随时结账——错放几件、白跑几趟、省多少查勘工时。laya 只把备注读成"缺几件单证 / 要不要到现场"。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1160
      Height = 21
      Caption = 
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【读备注给建议】（laya 读 30 条备注）→ ④ 左侧点一条 → ⑤ 点【查勘】/【直赔】/【转专家】 → ⑥ 看左下错放金额与右下两条策略曲线'
      Transparent = True
    end
  end
  object pnlBottom: TPanel
    Left = 0
    Top = 656
    Width = 1200
    Height = 220
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object lblTableCaption: TLabel
      Left = 8
      Top = 4
      Width = 640
      Height = 21
      Caption = '逐案判读与决定（可直接复制给复核员）'
    end
    object lblLogCaption: TLabel
      Left = 792
      Top = 4
      Width = 90
      Height = 21
      Caption = '运行日志'
    end
    object mmoTable: TMemo
      Left = 8
      Top = 28
      Width = 772
      Height = 184
      Anchors = [akLeft, akTop, akBottom]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object mmoLog: TMemo
      Left = 792
      Top = 28
      Width = 400
      Height = 184
      Anchors = [akLeft, akTop, akRight, akBottom]
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 1
    end
  end
  object pnlLeft: TPanel
    Left = 0
    Top = 104
    Width = 400
    Height = 552
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblQueueCaption: TLabel
      Left = 12
      Top = 4
      Width = 376
      Height = 21
      Caption = '待处理队列（点一条看法，再拍板）'
    end
    object lstQueue: TListBox
      Left = 12
      Top = 28
      Width = 376
      Height = 198
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Consolas'
      Font.Style = []
      ItemHeight = 20
      ParentFont = False
      TabOrder = 0
      OnClick = QueueClick
    end
    object lblCaseCaption: TLabel
      Left = 12
      Top = 230
      Width = 200
      Height = 21
      Caption = '当前案件与三方意见'
    end
    object mmoCase: TMemo
      Left = 12
      Top = 252
      Width = 376
      Height = 96
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -14
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 1
    end
    object lblStat: TLabel
      Left = 12
      Top = 352
      Width = 376
      Height = 62
      AutoSize = False
      Caption = '进度 0 / 0'
      WordWrap = True
    end
    object btnAccept: TButton
      Left = 12
      Top = 418
      Width = 118
      Height = 40
      Caption = '查勘'
      TabOrder = 2
      OnClick = btnAcceptClick
    end
    object btnReject: TButton
      Left = 140
      Top = 418
      Width = 118
      Height = 40
      Caption = '直赔'
      TabOrder = 3
      OnClick = btnRejectClick
    end
    object btnEscalate: TButton
      Left = 268
      Top = 418
      Width = 120
      Height = 40
      Caption = '转专家'
      TabOrder = 4
      OnClick = btnEscalateClick
    end
    object btnConnect: TButton
      Left = 12
      Top = 464
      Width = 182
      Height = 34
      Caption = '连接服务'
      TabOrder = 5
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 204
      Top = 464
      Width = 184
      Height = 34
      Caption = '读备注给建议（laya）'
      TabOrder = 6
      OnClick = btnRunClick
    end
    object lblService: TLabel
      Left = 12
      Top = 502
      Width = 376
      Height = 46
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
  end
  object pnlRight: TPanel
    Left = 400
    Top = 104
    Width = 800
    Height = 552
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblMainCaption: TLabel
      Left = 12
      Top = 4
      Width = 776
      Height = 21
      Caption = '混淆矩阵：本地规则 × 审计真值（红=漏判，橙=误判）'
    end
    object imgMain: TImage
      Left = 12
      Top = 26
      Width = 776
      Height = 268
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 296
      Width = 776
      Height = 42
      AutoSize = False
      Caption = '尚未判读。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 340
      Width = 776
      Height = 21
      Caption = '策略曲线：同样的查勘人力，排得不同，漏得不同'
    end
    object imgSecond: TImage
      Left = 12
      Top = 362
      Width = 776
      Height = 132
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 498
      Width = 776
      Height = 46
      AutoSize = False
      Caption = ''
      WordWrap = True
    end
  end
  object sbMain: TStatusBar
    Left = 0
    Top = 876
    Width = 1200
    Height = 24
    Panels = <>
    SimplePanel = True
  end
end

