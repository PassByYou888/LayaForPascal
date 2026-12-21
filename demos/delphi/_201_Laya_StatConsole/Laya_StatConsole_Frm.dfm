object LayaStatForm: TLayaStatForm
  Left = 0
  Top = 0
  Caption = '统计台 · 命令行 + 自然语言指令（VCL）'
  ClientHeight = 900
  ClientWidth = 1200
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -15
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  OnResize = FormResize
  TextHeight = 19
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1200
    Height = 104
    Align = alTop
    BevelOuter = bvNone
    Color = 16316664
    ParentBackground = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 16
      Top = 10
      Width = 420
      Height = 30
      Caption = '统计台（命令行 × 自然语言）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 3355443
      Font.Height = -23
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblPurpose: TLabel
      Left = 16
      Top = 46
      Width = 1160
      Height = 20
      AutoSize = False
      Caption = 
        '用途：这是第 4 种交互——整屏就是一个命令行。会敲命令的人直接敲，不会敲的人说人话，laya 负责把话翻成命令。'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 6710886
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object lblPath: TLabel
      Left = 16
      Top = 70
      Width = 1160
      Height = 20
      AutoSize = False
      Caption = 
        '操作路径：① 启动 laya → ② 点【连接服务】（不等它连上也照样能算） → ③ 在下框敲 desc / corr 温度 收率 / reg 温度 收率 / hist 收率，回车 → ④ 或者直接说“温度和收率有没有关系”，看它自己转成命令'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 6710886
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
  end
  object pnlBottom: TPanel
    Left = 0
    Top = 700
    Width = 1200
    Height = 178
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object lblLogCaption: TLabel
      Left = 12
      Top = 4
      Width = 200
      Height = 19
      AutoSize = False
      Caption = '运行日志（每次命令都留痕）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 6710886
      Font.Height = -14
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object lblService: TLabel
      Left = 12
      Top = 148
      Width = 1170
      Height = 22
      AutoSize = False
      Caption = '服务：尚未检查'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 6710886
      Font.Height = -14
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
    end
    object mmoLog: TMemo
      Left = 12
      Top = 26
      Width = 1176
      Height = 118
      Anchors = [akLeft, akTop, akRight]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -13
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
      WordWrap = False
    end
  end
  object pnlConsole: TPanel
    Left = 0
    Top = 104
    Width = 772
    Height = 596
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object mmoCon: TMemo
      Left = 12
      Top = 12
      Width = 748
      Height = 498
      Anchors = [akLeft, akTop, akRight]
      Color = 1973790
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 15527148
      Font.Height = -16
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssVertical
      TabOrder = 0
      WordWrap = False
    end
    object edtCmd: TEdit
      Left = 12
      Top = 520
      Width = 496
      Height = 34
      Anchors = [akLeft, akTop, akRight]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -17
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      TabOrder = 1
      OnKeyDown = edtCmdKeyDown
    end
    object btnSend: TButton
      Left = 516
      Top = 519
      Width = 116
      Height = 36
      Anchors = [akTop, akRight]
      Caption = '发送（Enter）'
      TabOrder = 2
      OnClick = btnSendClick
    end
    object btnClear: TButton
      Left = 640
      Top = 519
      Width = 120
      Height = 36
      Anchors = [akTop, akRight]
      Caption = '清屏'
      TabOrder = 3
      OnClick = btnClearClick
    end
    object lblInputHint: TLabel
      Left = 12
      Top = 560
      Width = 748
      Height = 22
      AutoSize = False
      Anchors = [akLeft, akTop, akRight]
      Caption = 
        '输入不认识的命令时会走 laya：它从 desc / corr / reg / hist / data 里选一个，再把参数挑出来'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 6710886
      Font.Height = -13
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object btnConnect: TButton
      Left = 12
      Top = 584
      Width = 160
      Height = 32
      Caption = '连接服务'
      TabOrder = 4
      OnClick = btnConnectClick
    end
  end
  object pnlRight: TPanel
    Left = 772
    Top = 104
    Width = 428
    Height = 596
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblChartCaption: TLabel
      Left = 12
      Top = 8
      Width = 400
      Height = 22
      AutoSize = False
      Caption = '图（随命令切换）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 3355443
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object imgMain: TImage
      Left = 12
      Top = 34
      Width = 404
      Height = 300
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblRightNote: TLabel
      Left = 12
      Top = 342
      Width = 404
      Height = 240
      AutoSize = False
      Anchors = [akLeft, akTop, akRight, akBottom]
      Caption = '（还没有图）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = 6710886
      Font.Height = -14
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
  end
  object sbMain: TStatusBar
    Left = 0
    Top = 878
    Width = 1200
    Height = 22
    Panels = <>
    SimplePanel = True
  end
end
