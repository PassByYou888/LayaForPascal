object LayaDoseForm: TLayaDoseForm
  Left = 0
  Top = 0
  Caption = '剂量反应 · 4PL 曲线拟合（VCL）'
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
      Width = 460
      Height = 33
      Caption = '剂量反应  (4PL · 阻尼高斯-牛顿)'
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
        '用途：拟合 Bottom/Top/EC50/Hill 并给标准误与 95% 区间，配残差图。剔除规则用备注关键字（可审计），laya 的判定只作第二意见，两者出入会明示。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1160
      Height = 21
      Caption = 
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【拟合曲线 + 判读备注】 → ④ 看 S 曲线与绿线 EC50、下方残差图与参数表'
      Transparent = True
    end
  end
  object pnlBottom: TPanel
    Left = 0
    Top = 626
    Width = 1200
    Height = 250
    Align = alBottom
    BevelOuter = bvNone
    TabOrder = 1
    object lblTableCaption: TLabel
      Left = 8
      Top = 4
      Width = 400
      Height = 21
      Caption = '参数估计、区间与剔除明细（可直接复制）'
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
      Top = 30
      Width = 770
      Height = 208
      Anchors = [akLeft, akTop, akBottom]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -14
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
      Height = 208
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
    Height = 522
    Align = alLeft
    BevelOuter = bvNone
    TabOrder = 2
    object lblParamCaption: TLabel
      Left = 12
      Top = 4
      Width = 356
      Height = 21
      Caption = '拟合结果（点【拟合】后刷新）'
    end
    object lblP1: TLabel
      Left = 12
      Top = 30
      Width = 356
      Height = 24
      Caption = 'Bottom: -'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -17
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      Transparent = True
    end
    object lblP2: TLabel
      Left = 12
      Top = 56
      Width = 356
      Height = 24
      Caption = 'Top: -'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -17
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      Transparent = True
    end
    object lblP3: TLabel
      Left = 12
      Top = 82
      Width = 356
      Height = 24
      Caption = 'EC50: -'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clMaroon
      Font.Height = -17
      Font.Name = 'Consolas'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
    end
    object lblP4: TLabel
      Left = 12
      Top = 108
      Width = 356
      Height = 24
      Caption = 'Hill: -'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -17
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      Transparent = True
    end
    object lblFit: TLabel
      Left = 12
      Top = 134
      Width = 356
      Height = 24
      Caption = '尚未拟合'
      Transparent = True
    end
    object btnConnect: TButton
      Left = 12
      Top = 166
      Width = 356
      Height = 32
      Caption = '连接服务'
      TabOrder = 0
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 204
      Width = 356
      Height = 44
      Caption = '拟合曲线 + 判读备注'
      TabOrder = 1
      OnClick = btnRunClick
    end
    object lblDataCaption: TLabel
      Left = 12
      Top = 256
      Width = 356
      Height = 21
      Caption = '测定记录 _data.csv（浓度nM|响应RU|备注）'
    end
    object mmoData: TMemo
      Left = 12
      Top = 280
      Width = 356
      Height = 140
      Anchors = [akLeft, akTop, akRight]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -13
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 2
    end
    object lblService: TLabel
      Left = 12
      Top = 426
      Width = 356
      Height = 84
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
  end
  object pnlRight: TPanel
    Left = 380
    Top = 104
    Width = 820
    Height = 522
    Align = alClient
    BevelOuter = bvNone
    TabOrder = 3
    object lblMainCaption: TLabel
      Left = 12
      Top = 6
      Width = 700
      Height = 21
      Caption = 'S 曲线：空心点是备注规则判为非常规、已从拟合中剔除的点'
    end
    object imgMain: TImage
      Left = 12
      Top = 28
      Width = 790
      Height = 246
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 278
      Width = 790
      Height = 44
      AutoSize = False
      Caption = '尚未拟合。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 324
      Width = 700
      Height = 21
      Caption = '残差图：点应随机落在 0 线两侧；系统性弯曲说明模型形式不对'
    end
    object imgSecond: TImage
      Left = 12
      Top = 346
      Width = 790
      Height = 122
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 470
      Width = 790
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
