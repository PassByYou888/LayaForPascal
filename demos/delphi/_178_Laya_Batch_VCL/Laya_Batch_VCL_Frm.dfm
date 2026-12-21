object LayaBatchForm: TLayaBatchForm
  Left = 260
  Top = 120
  Caption = '工单队列 · laya 批量分诊（VCL）'
  ClientHeight = 700
  ClientWidth = 1060
  Color = clBtnFace
  Font.Charset = GB2312_CHARSET
  Font.Color = clWindowText
  Font.Height = -16
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  PixelsPerInch = 96
  TextHeight = 21
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1060
    Height = 76
    Align = alTop
    BevelOuter = bvNone
    Color = 8404992
    ParentBackground = False
    ParentColor = False
    TabOrder = 0
    object lblTitle: TLabel
      Left = 16
      Top = 8
      Width = 520
      Height = 27
      Caption = '工单队列  ·  laya 批量分诊'
      Font.Charset = GB2312_CHARSET
      Font.Color = clWhite
      Font.Height = -21
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblSubtitle: TLabel
      Left = 18
      Top = 42
      Width = 600
      Height = 21
      Caption = '服务未连接 —— 先启动 laya（laya.cmd），再点【连接服务】'
      Font.Charset = GB2312_CHARSET
      Font.Color = 13562879
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      ParentFont = False
    end
    object btnConnect: TButton
      Left = 620
      Top = 18
      Width = 130
      Height = 38
      Anchors = [akTop, akRight]
      Caption = '连接服务'
      Font.Charset = GB2312_CHARSET
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      ParentFont = False
      TabOrder = 0
      OnClick = btnConnectClick
    end
    object btnReload: TButton
      Left = 760
      Top = 18
      Width = 130
      Height = 38
      Anchors = [akTop, akRight]
      Caption = '重载 CSV'
      Font.Charset = GB2312_CHARSET
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      ParentFont = False
      TabOrder = 1
      OnClick = btnReloadClick
    end
    object btnRun: TButton
      Left = 900
      Top = 18
      Width = 140
      Height = 38
      Anchors = [akTop, akRight]
      Caption = '开始批量'
      Font.Charset = GB2312_CHARSET
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      ParentFont = False
      TabOrder = 2
      OnClick = btnRunClick
    end
  end
  object sgResults: TStringGrid
    Left = 12
    Top = 88
    Width = 1036
    Height = 420
    Anchors = [akLeft, akTop, akRight, akBottom]
    ColCount = 8
    DefaultRowHeight = 24
    FixedCols = 0
    RowCount = 2
    Options = [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine, goColSizing, goRowSelect]
    TabOrder = 1
  end
  object mmoLog: TMemo
    Left = 12
    Top = 518
    Width = 1036
    Height = 158
    Anchors = [akLeft, akTop, akRight, akBottom]
    Font.Charset = GB2312_CHARSET
    Font.Color = clWindowText
    Font.Height = -15
    Font.Name = 'Consolas'
    Font.Style = []
    ParentFont = False
    ReadOnly = True
    ScrollBars = ssBoth
    TabOrder = 2
  end
  object sbMain: TStatusBar
    Left = 0
    Top = 681
    Width = 1060
    Height = 19
    Panels = <>
    SimplePanel = True
  end
  object TimerStart: TTimer
    Enabled = False
    Interval = 400
    OnTimer = TimerStartTimer
    Left = 24
    Top = 640
  end
end
