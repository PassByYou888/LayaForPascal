object LayaAgreeForm: TLayaAgreeForm
  Left = 0
  Top = 0
  Caption = '方法学比对 · 能不能换掉老方法（VCL）'
  ClientHeight = 900
  ClientWidth = 1200
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -15
  Font.Name = 'Microsoft YaHei UI'
  Font.Style = []
  OldCreateOrder = False
  Position = poScreenCenter
  OnClose = FormClose
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  OnResize = FormResize
  PixelsPerInch = 96
  TextHeight = 20
  object pnlHeader: TPanel
    Left = 0
    Top = 0
    Width = 1200
    Height = 104
    Align = alTop
    BevelOuter = bvNone
    TabOrder = 0
    object lblTitle: TLabel
      Left = 12
      Top = 6
      Width = 700
      Height = 32
      Caption = '方法学比对（Bland-Altman × 分级 kappa）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -24
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblPurpose: TLabel
      Left = 12
      Top = 40
      Width = 1176
      Height = 40
      AutoSize = False
      Caption = 
        '用途：同一批 40 份分样同时上参考法和待评法，判断新方法能不能替换旧方法。数值模式看偏倚与一致性限，分级模式看报告分级会不会变；相关系数再高也不能替代这两张图。'
      WordWrap = True
    end
    object lblPath: TLabel
      Left = 12
      Top = 80
      Width = 1176
      Height = 20
      AutoSize = False
      Caption = 
        '操作路径：① 启动 laya 服务 → ② 点【连接服务】 → ③ 点【重算】（Bland-Altman、回归、迁移矩阵、500 次 bootstrap）→ ④ 点【数值一致性】/【分级一致性】切换看两套结论 → ⑤ 看右下日志里 laya 对运行备注的判读'
      WordWrap = True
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
      Width = 700
      Height = 20
      Caption = '逐对明细（按 |差值| 从大到小，离群一眼可见）'
    end
    object lblLogCaption: TLabel
      Left = 792
      Top = 4
      Width = 90
      Height = 20
      Caption = '运行日志'
    end
    object mmoTable: TMemo
      Left = 8
      Top = 26
      Width = 772
      Height = 176
      Anchors = [akLeft, akTop, akBottom]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -13
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
      ReadOnly = True
      ScrollBars = ssBoth
      TabOrder = 0
    end
    object mmoLog: TMemo
      Left = 792
      Top = 26
      Width = 400
      Height = 176
      Anchors = [akLeft, akTop, akRight, akBottom]
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -13
      Font.Name = 'Consolas'
      Font.Style = []
      ParentFont = False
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
    object lblModeCaption: TLabel
      Left = 12
      Top = 4
      Width = 200
      Height = 20
      Caption = '两套看法，切换着读'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblStat: TLabel
      Left = 12
      Top = 100
      Width = 356
      Height = 244
      AutoSize = False
      Caption = '（等待计算）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -14
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = []
      ParentFont = False
      WordWrap = True
    end
    object lblDataCaption: TLabel
      Left = 12
      Top = 330
      Width = 300
      Height = 20
      Caption = '交给 laya 的统计摘要（界面上就是这段原文）'
    end
    object lblService: TLabel
      Left = 12
      Top = 512
      Width = 356
      Height = 40
      AutoSize = False
      Caption = '服务：尚未检查'
      WordWrap = True
    end
    object btnNumeric: TButton
      Left = 12
      Top = 26
      Width = 356
      Height = 34
      Caption = '数值一致性（Bland-Altman + 回归）'
      TabOrder = 0
      OnClick = btnNumericClick
    end
    object btnGrade: TButton
      Left = 12
      Top = 64
      Width = 356
      Height = 34
      Caption = '分级一致性（5×5 迁移矩阵 + kappa）'
      TabOrder = 1
      OnClick = btnGradeClick
    end
    object mmoNotes: TMemo
      Left = 12
      Top = 350
      Width = 356
      Height = 74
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
    object lblVerdict: TLabel
      Left = 12
      Top = 426
      Width = 356
      Height = 44
      AutoSize = False
      Caption = 'laya：（等待结论）'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clGray
      Font.Height = -14
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
      WordWrap = True
    end
    object btnRun: TButton
      Left = 12
      Top = 474
      Width = 174
      Height = 32
      Caption = '重算（进线程）'
      TabOrder = 3
      OnClick = btnRunClick
    end
    object btnConnect: TButton
      Left = 194
      Top = 474
      Width = 174
      Height = 32
      Caption = '连接服务'
      TabOrder = 4
      OnClick = btnConnectClick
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
      Top = 4
      Width = 796
      Height = 20
      AutoSize = False
      Caption = 'Bland-Altman'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object imgMain: TImage
      Left = 12
      Top = 26
      Width = 796
      Height = 268
    end
    object lblMainNote: TLabel
      Left = 12
      Top = 298
      Width = 796
      Height = 54
      AutoSize = False
      Caption = '（等待计算）'
      WordWrap = True
    end
    object lblSecondCaption: TLabel
      Left = 12
      Top = 356
      Width = 796
      Height = 20
      AutoSize = False
      Caption = '散点与恒等线'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -15
      Font.Name = 'Microsoft YaHei UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object imgSecond: TImage
      Left = 12
      Top = 378
      Width = 796
      Height = 122
    end
    object lblSecondNote: TLabel
      Left = 12
      Top = 504
      Width = 796
      Height = 52
      AutoSize = False
      Caption = '（等待计算）'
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
