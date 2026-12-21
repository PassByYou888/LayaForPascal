object LayaReliabilityForm: TLayaReliabilityForm
  Left = 0
  Top = 0
  Caption = '可靠性分析 · Weibull 极大似然与保修预测（VCL）'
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
      Caption = '可靠性  (Weibull MLE · B10)'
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
        '用途：含右删失的 Weibull 极大似然拟合，给形状/尺度、B10、MTTF 与保修返修预测；laya 读维修工单判出误用，再看剔除后的重拟合。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1150
      Height = 21
      Caption =
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】  →  ③ 点【运行可靠性分析】 → ④ 看概率图、累计返修曲线与左下参数表'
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
      Width = 320
      Height = 21
      Caption = '参数估计、B10/MTTF 与保修预测（可直接复制）'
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
    object lblDataCaption: TLabel
      Left = 12
      Top = 10
      Width = 350
      Height = 21
      Caption = '保修工单 _data.csv（编号|工作时长h|失效1/0|失效模式描述）'
    end
    object lblService: TLabel
      Left = 12
      Top = 344
      Width = 356
      Height = 64
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
    object mmoData: TMemo
      Left = 12
      Top = 36
      Width = 356
      Height = 300
      Anchors = [akLeft, akTop, akRight]
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object btnConnect: TButton
      Left = 12
      Top = 416
      Width = 356
      Height = 40
      Caption = '连接服务'
      TabOrder = 1
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 464
      Width = 356
      Height = 48
      Caption = '运行可靠性分析（Weibull MLE）'
      TabOrder = 2
      OnClick = btnRunClick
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
      Caption = 'Weibull 概率图：点越贴近直线，Weibull 假设越成立；斜率即形状参数'
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 318
      Width = 790
      Height = 44
      AutoSize = False
      Caption = '尚未运行：连接服务后点【运行可靠性分析】。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 366
      Width = 700
      Height = 21
      Caption = '累计返修率预测：竖线是保修截止点，柱为分年度返修率'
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
    object imgMain: TImage
      Left = 12
      Top = 32
      Width = 790
      Height = 280
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object imgSecond: TImage
      Left = 12
      Top = 387
      Width = 790
      Height = 130
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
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
