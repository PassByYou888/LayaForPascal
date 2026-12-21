object LayaAqlForm: TLayaAqlForm
  Left = 0
  Top = 0
  Caption = '抽样验收 · OC 曲线与 AQL/LTPD 风险（VCL）'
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
      Top = 10
      Width = 330
      Height = 33
      Caption = '抽样验收  (OC · AOQL)'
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
      Width = 1150
      Height = 21
      Caption = 
        '用途：给定批量 N、样本 n、接收数 Ac，算 OC 曲线与 AQL/LTPD 两处风险，并给 AOQL；改参数即时重算。laya 只从检验备注里抽件数。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1150
      Height = 21
      Caption = 
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 改 N/n/Ac/AQL/LTPD（松开即重算）→ ④ 看 OC 曲线族、AOQ 曲线与左下方案表'
      Transparent = True
    end
  end
  object pnlBottom: TPanel
    Left = 0
    Top = 666
    Width = 1200
    Height = 210
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object lblTableCaption: TLabel
      Left = 8
      Top = 4
      Width = 420
      Height = 21
      Caption = '候选方案对比与推荐（可直接复制）'
    end
    object lblLogCaption: TLabel
      Left = 792
      Top = 4
      Width = 90
      Height = 21
      Anchors = [akLeft, akTop]
      Caption = '运行日志'
    end
    object mmoTable: TMemo
      Left = 8
      Top = 30
      Width = 770
      Height = 172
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
      Top = 30
      Width = 400
      Height = 172
      Anchors = [akLeft, akTop, akRight, akBottom]
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 1
    end
  end
  object pnlLeft: TPanel
    Left = 0
    Top = 104
    Width = 380
    Height = 562
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblParamCaption: TLabel
      Left = 12
      Top = 8
      Width = 356
      Height = 21
      Caption = '抽样方案参数（输入框改动 300 ms 后自动重算）'
    end
    object lblLot: TLabel
      Left = 12
      Top = 42
      Width = 90
      Height = 21
      Caption = '批量 N'
    end
    object edLot: TEdit
      Left = 108
      Top = 38
      Width = 120
      Height = 29
      TabOrder = 0
      Text = '2000'
    end
    object lblSamp: TLabel
      Left = 12
      Top = 74
      Width = 90
      Height = 21
      Caption = '样本 n'
    end
    object edSamp: TEdit
      Left = 108
      Top = 70
      Width = 120
      Height = 29
      TabOrder = 1
      Text = '80'
    end
    object lblAcc: TLabel
      Left = 12
      Top = 106
      Width = 90
      Height = 21
      Caption = '接收数 Ac'
    end
    object edAcc: TEdit
      Left = 108
      Top = 102
      Width = 120
      Height = 29
      TabOrder = 2
      Text = '2'
    end
    object lblAql: TLabel
      Left = 12
      Top = 138
      Width = 90
      Height = 21
      Caption = 'AQL (%)'
    end
    object edAql: TEdit
      Left = 108
      Top = 134
      Width = 120
      Height = 29
      TabOrder = 3
      Text = '1.0'
    end
    object lblLtpd: TLabel
      Left = 12
      Top = 170
      Width = 90
      Height = 21
      Caption = 'LTPD (%)'
    end
    object edLtpd: TEdit
      Left = 108
      Top = 166
      Width = 120
      Height = 29
      TabOrder = 4
      Text = '5.0'
    end
    object lblRisk: TLabel
      Left = 12
      Top = 206
      Width = 356
      Height = 52
      AutoSize = False
      Caption = '风险：待计算'
      WordWrap = True
    end
    object btnConnect: TButton
      Left = 12
      Top = 264
      Width = 356
      Height = 36
      Caption = '连接服务'
      TabOrder = 5
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 306
      Width = 356
      Height = 42
      Caption = '重新计算方案（OC + AOQ + 对比）'
      TabOrder = 6
      OnClick = btnRunClick
    end
    object lblDataCaption: TLabel
      Left = 12
      Top = 358
      Width = 356
      Height = 21
      Caption = '历史抽检记录 _data.csv（批号|N|n|Ac|登记件数|备注）'
    end
    object mmoData: TMemo
      Left = 12
      Top = 382
      Width = 356
      Height = 92
      Anchors = [akLeft, akTop, akRight]
      ScrollBars = ssBoth
      TabOrder = 7
    end
    object lblService: TLabel
      Left = 12
      Top = 482
      Width = 356
      Height = 62
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
  end
  object pnlRight: TPanel
    Left = 380
    Top = 104
    Width = 820
    Height = 562
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblMainCaption: TLabel
      Left = 12
      Top = 8
      Width = 700
      Height = 21
      Caption = 'OC 曲线族：同一 n 下不同接收数 Ac 的接收概率（横轴 = 批不合格率 %）'
    end
    object imgMain: TImage
      Left = 12
      Top = 32
      Width = 790
      Height = 280
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 318
      Width = 790
      Height = 44
      AutoSize = False
      Caption = '尚未计算：改参数会自动重算，也可以点【重新计算方案】。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 366
      Width = 700
      Height = 21
      Caption = 'AOQ 曲线：平均检出质量，峰值即 AOQL'
    end
    object imgSecond: TImage
      Left = 12
      Top = 387
      Width = 790
      Height = 130
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 521
      Width = 790
      Height = 26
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
