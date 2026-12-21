object LayaErlangForm: TLayaErlangForm
  Left = 0
  Top = 0
  Caption = '坐席容量 · Erlang C 排队决策（VCL）'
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
      Width = 420
      Height = 33
      Caption = '坐席容量  (Erlang C · 排队决策)'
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
        '用途：读一天的半小时来电分布，按 M/M/c 算不同坐席数下的等待与服务水平，给出"最少几个人刚好达标"。此窗口不用模型，排队论本身就有解析解。'
      Transparent = True
    end
    object lblPath: TLabel
      Left = 16
      Top = 74
      Width = 1160
      Height = 21
      Caption = 
        '操作路径：① 直接看左侧参数（已按数据算好日均来电） → ② 改任一参数 300 ms 后自动重算 → ③ 看等待曲线陡坡、服务水平柱与左下扫描表'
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
      Width = 400
      Height = 21
      Caption = '坐席数扫描与结论（可直接复制）'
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
      Top = 6
      Width = 356
      Height = 21
      Caption = '排班参数（改动 300 ms 后自动重算）'
    end
    object lblLambda: TLabel
      Left = 12
      Top = 34
      Width = 200
      Height = 21
      Caption = '来电强度 λ（通/小时）'
    end
    object lblAht: TLabel
      Left = 12
      Top = 70
      Width = 200
      Height = 21
      Caption = '平均处理时长 AHT（秒）'
    end
    object lblTarget: TLabel
      Left = 12
      Top = 106
      Width = 200
      Height = 21
      Caption = '目标服务水平（%）'
    end
    object lblSecs: TLabel
      Left = 12
      Top = 142
      Width = 200
      Height = 21
      Caption = '达标等待阈值（秒）'
    end
    object lblCost: TLabel
      Left = 12
      Top = 178
      Width = 200
      Height = 21
      Caption = '单坐席成本（元/小时）'
    end
    object lblVerdict: TLabel
      Left = 12
      Top = 214
      Width = 356
      Height = 40
      AutoSize = False
      Caption = '结论：待计算'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clMaroon
      Font.Height = -17
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      Transparent = True
      WordWrap = True
    end
    object lblDataCaption: TLabel
      Left = 12
      Top = 260
      Width = 356
      Height = 21
      Caption = '来电分布 _data.csv（时段|来电数|AHT秒）'
    end
    object mmoData: TMemo
      Left = 12
      Top = 286
      Width = 356
      Height = 160
      Anchors = [akLeft, akTop, akRight]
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
    object edLambda: TEdit
      Left = 236
      Top = 30
      Width = 132
      Height = 29
      TabOrder = 1
    end
    object edAht: TEdit
      Left = 236
      Top = 66
      Width = 132
      Height = 29
      TabOrder = 2
    end
    object edTarget: TEdit
      Left = 236
      Top = 102
      Width = 132
      Height = 29
      TabOrder = 3
    end
    object edSecs: TEdit
      Left = 236
      Top = 138
      Width = 132
      Height = 29
      TabOrder = 4
    end
    object edCost: TEdit
      Left = 236
      Top = 174
      Width = 132
      Height = 29
      TabOrder = 5
    end
    object btnRun: TButton
      Left = 12
      Top = 458
      Width = 356
      Height = 52
      Caption = '重新算一遍（改参数会自动算，这里是手动兜底）'
      TabOrder = 6
      OnClick = btnRunClick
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
      Caption = '平均等待 vs 坐席数：先陡后平，绿线是最小达标点'
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 282
      Width = 790
      Height = 42
      AutoSize = False
      Caption = '尚未计算。'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 328
      Width = 700
      Height = 21
      Caption = '服务水平 vs 坐席数：红线为目标，柱子刚过线的那个人数就是答案'
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 480
      Width = 790
      Height = 34
      AutoSize = False
      Caption = ''
      WordWrap = True
    end
    object imgMain: TImage
      Left = 12
      Top = 30
      Width = 790
      Height = 248
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
    object imgSecond: TImage
      Left = 12
      Top = 352
      Width = 790
      Height = 124
      Anchors = [akLeft, akTop, akRight]
      Stretch = True
    end
  end  object sbMain: TStatusBar
    Left = 0
    Top = 876
    Width = 1200
    Height = 24
    Panels = <>
    SimplePanel = True
  end
end
