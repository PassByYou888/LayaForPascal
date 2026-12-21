object LayaStreamForm: TLayaStreamForm
  Left = 0
  Top = 0
  Caption = '在线流控看板 · X 图 / EWMA / CUSUM（VCL）'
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
      Width = 460
      Height = 33
      Caption = '在线流控  (X · EWMA · CUSUM)'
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
        '用途：200 片 CMP 厚度一片一片推过来，X 图、EWMA、双侧 CUSUM 同时在跑；谁先越界谁报警，报警时由你决定停线还是调机。laya 只读设备维护记录，判断这次偏移是不是已知干预。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1160
      Height = 21
      Caption = 
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【开始推流】看两条监控跑起来 → ④ 报警灯变色后点【停线读记录】或【调机】 → ⑤ 看底部停线记录与维护记录对照'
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
      Width = 620
      Height = 21
      Caption = '停线 / 调机记录与维护记录对照（可直接复制）'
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
      Height = 174
      Anchors = [akLeft, akTop, akBottom]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -12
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
      Height = 174
      Anchors = [akLeft, akTop, akRight, akBottom]
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 1
    end
  end
  object pnlLeft: TPanel
    Left = 0
    Top = 104
    Width = 360
    Height = 562
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblParamCaption: TLabel
      Left = 12
      Top = 4
      Width = 336
      Height = 21
      Caption = '推流与动作'
    end
    object lblSpeed: TLabel
      Left = 12
      Top = 34
      Width = 150
      Height = 21
      Caption = '出片间隔 (ms)'
    end
    object edSpeed: TEdit
      Left = 176
      Top = 30
      Width = 92
      Height = 29
      TabOrder = 0
      Text = '150'
    end
    object lblAlarm: TLabel
      Left = 12
      Top = 70
      Width = 336
      Height = 84
      AutoSize = False
      Caption = '在控'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clGreen
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      WordWrap = True
    end
    object lblStat: TLabel
      Left = 12
      Top = 152
      Width = 336
      Height = 132
      AutoSize = False
      Caption = '已推 0 片'
      WordWrap = True
    end
    object btnStart: TButton
      Left = 12
      Top = 288
      Width = 336
      Height = 40
      Caption = '开始推流'
      TabOrder = 1
      OnClick = btnStartClick
    end
    object btnPause: TButton
      Left = 12
      Top = 334
      Width = 336
      Height = 36
      Caption = '停线读记录（laya 读维护日志）'
      TabOrder = 2
      OnClick = btnPauseClick
    end
    object btnAdjust: TButton
      Left = 12
      Top = 376
      Width = 336
      Height = 40
      Caption = '调机（抵消当前偏移）'
      TabOrder = 3
      OnClick = btnAdjustClick
    end
    object btnConnect: TButton
      Left = 12
      Top = 424
      Width = 336
      Height = 34
      Caption = '连接服务'
      TabOrder = 4
      OnClick = btnConnectClick
    end
    object lblService: TLabel
      Left = 12
      Top = 464
      Width = 336
      Height = 46
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
  end
  object pnlRight: TPanel
    Left = 360
    Top = 104
    Width = 840
    Height = 562
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblMainCaption: TLabel
      Left = 12
      Top = 4
      Width = 816
      Height = 21
      Caption = 'X 图 + EWMA：散点与平滑线，红色 3σ、蓝色 EWMA 限'
    end
    object imgMain: TImage
      Left = 12
      Top = 26
      Width = 816
      Height = 272
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 300
      Width = 816
      Height = 44
      AutoSize = False
      Caption = '尚未开始。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 346
      Width = 816
      Height = 21
      Caption = '双侧 CUSUM：累积偏差，抓慢漂'
    end
    object imgSecond: TImage
      Left = 12
      Top = 368
      Width = 816
      Height = 122
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 494
      Width = 816
      Height = 50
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
