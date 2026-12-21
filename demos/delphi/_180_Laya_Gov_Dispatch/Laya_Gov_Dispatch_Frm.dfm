object LayaGovDispatchForm: TLayaGovDispatchForm
  Left = 0
  Top = 0
  Caption = '12345 政务热线 · laya 智能派单'
  ClientHeight = 780
  ClientWidth = 1120
  Color = 16316664
  Font.Charset = GB2312_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  TextHeight = 21
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1120
    Height = 76
    Align = alTop
    BevelOuter = bvNone
    Color = 3211264
    ParentBackground = False
    ParentColor = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 18
      Top = 10
      Width = 620
      Height = 30
      Caption = '12345 政务热线 · 工单智能派单'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWhite
      Font.Height = -24
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
    end
    object lblSub: TLabel
      Left = 20
      Top = 46
      Width = 700
      Height = 21
      Caption = '服务：未连接 —— 先运行 laya.cmd    ·    模型：laya-multilingual    ·    结果需人工确认'
      Font.Charset = GB2312_CHARSET
      Font.Color = 15921906
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      Transparent = True
    end
    object btnConnect: TButton
      Left = 930
      Top = 18
      Width = 170
      Height = 40
      Anchors = [akTop, akRight]
      Caption = '连接服务'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      TabOrder = 0
      OnClick = btnConnectClick
    end
  end
  object sbMain: TStatusBar
    Left = 0
    Top = 756
    Width = 1120
    Height = 24
    Align = alBottom
    Panels = <>
    SimplePanel = True
    SimpleText = '就绪'
  end
  object pnlFooter: TPanel
    Left = 0
    Top = 636
    Width = 1120
    Height = 120
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object mmoLog: TMemo
      Left = 0
      Top = 0
      Width = 1120
      Height = 120
      Align = alClient
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssVertical
      TabOrder = 0
      WordWrap = False
    end
  end
  object pnlBatch: TPanel
    Left = 0
    Top = 426
    Width = 1120
    Height = 210
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 2
    object lblBatchCap: TLabel
      Left = 14
      Top = 4
      Width = 500
      Height = 21
      Caption = '批量派单结果（点"批量派单"或自测时自动生成）'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object btnBatch: TButton
      Left = 916
      Top = 1
      Width = 190
      Height = 27
      Anchors = [akTop, akRight]
      Caption = '批量派单（7 条）'
      TabOrder = 1
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      OnClick = btnBatchClick
    end
    object grid: TStringGrid
      Left = 14
      Top = 30
      Width = 1092
      Height = 172
      Anchors = [akLeft, akTop, akRight, akBottom]
      ColCount = 6
      DefaultColWidth = 120
      DefaultRowHeight = 24
      FixedCols = 0
      RowCount = 8
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      Options = [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine, goRangeSelect]
      ParentFont = False
      TabOrder = 0
      ColWidths = (
        112
        300
        128
        88
        78
        96)
    end
  end
  object pnlLeft: TPanel
    Left = 0
    Top = 76
    Width = 440
    Height = 350
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 3
    object lblCaseHint: TLabel
      Left = 14
      Top = 8
      Width = 120
      Height = 21
      Caption = '工单内容'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblHint: TLabel
      Left = 208
      Top = 306
      Width = 216
      Height = 44
      Caption = '切换示例可看不同诉求，低置信度会自动转人工'
      Font.Charset = GB2312_CHARSET
      Font.Color = 6447714
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object cbCase: TComboBox
      Left = 14
      Top = 34
      Width = 410
      Height = 29
      Anchors = [akLeft, akTop, akRight]
      Style = csDropDownList
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      TabOrder = 0
      OnChange = cbCaseChange
    end
    object mmoCase: TMemo
      Left = 14
      Top = 70
      Width = 410
      Height = 226
      Anchors = [akLeft, akTop, akRight, akBottom]
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      ScrollBars = ssVertical
      TabOrder = 1
      WordWrap = True
    end
    object btnRun: TButton
      Left = 14
      Top = 304
      Width = 180
      Height = 40
      Caption = '开始派单'
      Default = True
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      TabOrder = 2
      OnClick = btnRunClick
    end
  end
  object pnlRight: TPanel
    Left = 440
    Top = 76
    Width = 680
    Height = 350
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 4
    object lblDeptCap: TLabel
      Left = 14
      Top = 6
      Width = 400
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '归口部门（概率分布，共 7 个候选）'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object imgDept: TImage
      Left = 14
      Top = 30
      Width = 652
      Height = 150
      Anchors = [akLeft, akTop, akRight]
    end
    object lblGate: TLabel
      Left = 14
      Top = 186
      Width = 652
      Height = 30
      Anchors = [akLeft, akTop, akRight]
      AutoSize = False
      Caption = '处置建议：等待判定'
      Font.Charset = GB2312_CHARSET
      Font.Color = 6447714
      Font.Height = -20
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblUrg: TLabel
      Left = 14
      Top = 222
      Width = 652
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '紧急度'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object imgUrg: TImage
      Left = 14
      Top = 246
      Width = 652
      Height = 18
      Anchors = [akLeft, akTop, akRight]
    end
    object lblEmo: TLabel
      Left = 14
      Top = 268
      Width = 652
      Height = 21
      Anchors = [akLeft, akTop, akRight]
      Caption = '情绪激烈度'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWindowText
      Font.Height = -16
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object imgEmo: TImage
      Left = 14
      Top = 292
      Width = 652
      Height = 18
      Anchors = [akLeft, akTop, akRight]
    end
    object lblDetail: TLabel
      Left = 14
      Top = 314
      Width = 652
      Height = 28
      Anchors = [akLeft, akTop, akRight, akBottom]
      AutoSize = False
      Caption = '尚未调用 laya。'
      Font.Charset = GB2312_CHARSET
      Font.Color = 6447714
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
  end
end
