object LayaPertForm: TLayaPertForm
  Left = 0
  Top = 0
  Caption = '计划承诺 · 蒙特卡洛 PERT（VCL）'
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
      Width = 480
      Height = 33
      Caption = '计划承诺  (蒙特卡洛 · PERT 网络)'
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
        '用途：三时估计 + 2 万次三角分布抽样，给出工期分布与 P50/P80/P90，以及每个活动"落在关键路径上"的比例。计划值只是中位数，不是承诺。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1160
      Height = 21
      Caption = 
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【跑 2 万次模拟】 → ④ 看累积分布灰线(计划)/绿线(P80)与关键度柱'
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
      Width = 440
      Height = 21
      Caption = '分位点、关键度与风险登记（可直接复制）'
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
      Caption = '模拟参数'
    end
    object lblRuns: TLabel
      Left = 12
      Top = 34
      Width = 200
      Height = 21
      Caption = '模拟次数'
    end
    object edRuns: TEdit
      Left = 236
      Top = 30
      Width = 132
      Height = 29
      TabOrder = 0
    end
    object lblGoal: TLabel
      Left = 12
      Top = 70
      Width = 210
      Height = 21
      Caption = '承诺工期（工作日）'
    end
    object edGoal: TEdit
      Left = 236
      Top = 66
      Width = 132
      Height = 29
      TabOrder = 1
    end
    object lblVerdict: TLabel
      Left = 12
      Top = 104
      Width = 356
      Height = 46
      AutoSize = False
      Caption = '结论：待模拟'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clMaroon
      Font.Height = -17
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
      WordWrap = True
    end
    object btnConnect: TButton
      Left = 12
      Top = 158
      Width = 356
      Height = 32
      Caption = '连接服务'
      TabOrder = 2
      OnClick = btnConnectClick
    end
    object btnRun: TButton
      Left = 12
      Top = 196
      Width = 356
      Height = 44
      Caption = '跑 2 万次模拟'
      TabOrder = 3
      OnClick = btnRunClick
    end
    object lblDataCaption: TLabel
      Left = 12
      Top = 248
      Width = 356
      Height = 21
      Caption = '网络 _data.csv（id|名称|O|M|P|前置|备注）'
    end
    object mmoData: TMemo
      Left = 12
      Top = 272
      Width = 356
      Height = 146
      Anchors = [akLeft, akTop, akRight]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -13
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 4
    end
    object lblService: TLabel
      Left = 12
      Top = 424
      Width = 356
      Height = 86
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
      Caption = '完工时间累积分布：灰线=计划值，绿线=P80，红线=80% 水平'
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
      Caption = '尚未模拟。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 324
      Width = 700
      Height = 21
      Caption = '关键度：每个活动在某次模拟中成为关键路径的比例'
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
