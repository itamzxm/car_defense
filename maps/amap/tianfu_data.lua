-- tianfu_data.lua
-- 天赋静态数据表（从 tianfu.lua 抽取）：tianfu_categories 职业分类表 + tianfu_icons 图标映射表

local Data = {}

Data.tianfu_categories = {
    mage = {                                    -- 法师类天赋（通过虫子，召唤物战斗，魔法相关）
       'yl',                                   -- 鱼灵
        'mlzq',                                 -- 魔力之泉
        'yubaobao',                             -- 鱼宝宝
        'smmf',                                 -- 魔法盾
        'kls',                                  -- 傀儡师
        'mfxt',                                 -- 魔法学徒
        'wlfs',                                 -- 亡灵法师
        'juemuren',                             -- 掘墓人
        'hmds',                                 -- 黑魔导师
        'zhs',                                   -- 黑暗召唤
       --  'jgq',                                  -- 微型法术激光枪
        'mzqz',                                 -- 魔杖窃贼
        'mijingzhang',                          -- 魔晶杖
        'juqichengjian',                        -- 聚气成剑
        'fali',                                 -- 法力光环
       -- 'fumo',                                 -- 附魔
        'jifengbu',                             -- 疾风步
        'morefali',                             -- 备用法力瓶
        'xxzb',                                 -- 鲜血之杯
        'yjjn',                                 -- 应急胶囊
        'leitingwanjun',                        -- 雷霆万钧
        'tls',                                  -- 通灵术
        'cjs',                                  -- 传教士
        'fish',                                 -- 钓鱼佬
        'yfz',                                  --鱼贩子
        'yuer',                                 -- 鱼饵
        'bei_dong_zhao_huan',                   -- 被动召唤
        --'wanglingdajun',                        -- 亡灵大军
        'shen_fa',                              -- 神罚
        'dianjiqiang',                          --电击枪
        'xxyd',                                 -- 鲜血涌动
        'mlst',                                 -- 魔力升腾
        'smlw',                                 -- 神秘礼物
        'xybg',                                 -- 小鱼饼干
        'hyll',                                 -- 好运连连
        'jika',                                  --集卡
        'zhuoshao',                             --灼烧
        'tianzhao',                             --天照
        'tieshenhuwei',                         --贴身护卫
          'chuanqibaozang',                    --传说宝藏
        'falibiqu',  -- 法力汲取
        'wanlaotianlei',  -- 万牢天雷引
        'shandianwulianbian',  -- 闪电五连鞭
        'diyu_rongyan',        -- 地狱熔岩
        'shui_hu_fu',  -- 水护符
        'shui_dun',  -- 水遁
        'htms',  -- 红图抹杀
        'tishenshu',  -- 替身术
        'fengyinjuanzhou',  -- 封印卷轴
        'dijiaojiaotu',  -- 低阶教徒
        'wuxingjue',  -- 五行诀
       -- 'weiyang',  -- 喂养
        --'xunshoushi',  -- 驯兽师
        'shimozhe',  -- 噬魔者
        'mdt',  -- 魔盗团
        'shalujingyan', -- 杀戮经验
        'yanmo',  -- 炎魔
        'yuediaoyuerou', -- 越钓越肉
        'zidongfanmai',  -- 自动贩卖机
        'huoliyu',        -- 活力鱼
        'njbomb',          -- 黏土炸弹
        -- T3-B 新卡（法师）
        'wangzhezhengmu',  -- 亡者征募
        'fenshenmifa',     -- 焚身秘法
        'yuxunqi',         -- 渔汛期
        'lianjinpeidui',   -- 炼金配对
        'shifutilian',     -- 食腐提炼
        'guzhuyizhi',      -- 孤注一掷
        'huixiang',        -- 回响
        'chaopindianwang', -- 超频电网
        'qiling',          -- 起灵
        'zhuanyun',        -- 转运
    },
    builder = {      -- 建造者类天赋（建设基地，敏捷相关，资源经济）
        'rsrl',      -- 肉身熔炉
        'fuzhushou', -- 辅助手
       -- 'wuqidashi', -- 武器大师
        'scmcc',     -- 深层采矿车
       -- 'rlfdz',     -- 人力发电站
        'ylsgd',     -- 幽灵施工队
        'gcd',       -- 工程队
        'keyan',     -- 科研人员
        'bpz',       -- 奔跑者
        'fangshou',  -- 城防建设者
        'dianluban', -- 芯片工人
        'jiguang',   -- 激光炮塔生产线
        'sansan',    -- 三三合成
        'bujiwu',    -- 布吉舞者
        'kytd',      -- 科研团队
        'djrc',      -- 顶尖人才
        'tann',      -- 探囊
        'jndd',      -- 江南大盗
        'bulider',   -- 建筑师
        'ycj',       -- 印钞机
        'jxhx',      -- 机械核心
        'touqian',   -- 机敏的小偷
        'ftlt',      -- 垃圾佬
        'kxj',       -- 科学家
        'xueshu',    -- 学术剽窃
        'junhuo',    -- 子弹工厂,
        'dgjx',      -- 帝国军饷
        'yanfayanjiuzhongxin',--研发中心
        'kejigongsi', -- 科技公司
        'chuanqibaozang',--传说宝藏
        'zishenzhuanjia',--资深专家
        'mokuaizhuangjia',--模块装甲
        'gycs',       -- 工业城市
        'shoucuo_de_shen', -- 手搓的神
        'dcrg',       -- 电磁干扰
        'shouyiren',   -- 手艺人
        'xuetu',       -- 学徒
        'gongchengche', -- 工程车
        'jiansheche',   -- 建设车
        'yelianche',    -- 冶炼车
        'jidiche',      -- 基地车
        'beibaozhengli', -- 虚空物流协议
        'waixinglaike', -- 外星来客
        'tesla_battery', -- 特斯拉蓄电池
        'hd',           -- 皇帝
        'small_buss', -- 小商人
        'qiche_ren', -- 汽车人
        'haiguanfang',
        'jqrpu',       -- 机器人仆从
        -- T3-B 新卡（建造者）
        'chezaiduannpeng', -- 车载暖棚
        'xuefuwuche',      -- 学富五车
        'qianchuanguihai', -- 千川归海
        'tianshitouzi',    -- 天使投资
        'zhuleishu',       -- 筑垒术
        'gongbingcanmou',  -- 工兵参谋
    },
    fighter = {          -- 战斗者类天赋（通过增强自身能力战斗，力量和活力相关）
        'shengguangzhongji', -- 圣光重击
        'gongshengti', -- 共生体
        'hushenfu',      -- 护身符
        'chongfengxianzhen', -- 冲锋陷阵
        'jingzhunzhidao', -- 精准制导
        'lianhejuntuan', -- 联合军团
        'rsrl',          -- 肉身熔炉
        'xly',           -- 新兵训练营
        'mbz',           -- 漫步者
         'yhw',           -- 复制指环
        'zdfs2',         -- 自动导弹发射器2
        'daodaoku',      -- 导弹库
      --  'fkdda',         -- 疯狂导弹A型
        --'fkddb',         -- 疯狂导弹B型
        'zdfs',          -- 自动导弹发射器
        'xxyd',          -- 鲜血涌动
        'jingong',       -- 进攻！战斗!
        'genben',        -- 小跟班
        'sglz',            -- 圣光礼赞
        'xuebao',          -- 血爆
        'shoujiao_wuqi',   -- 收缴武器
        'danmu_gongji',    -- 弹幕攻击
        'boom_player',     -- 炸弹人
        'qns',             -- 全能神
        'wjjt',            -- 无尽军团
        'sgj',             -- 赏金猎人
        'baot',            -- 暴徒
        'xixue',           -- 蠕虫

        'fatiao',          -- 发条
        'wolf',            -- 狼人
       -- 'jiantazhe',       -- 践踏者
        'youxia',          -- 游侠
        'caijuezhe',       -- 裁决者
        'peishentuanyuan', -- 陪审团
        'rs',              -- 热血
        'honzha',          -- 轰炸
        'chifu',           -- 赤服
        'tianshi',         -- 天使
        'relife',          -- 复活
        'sxf',             -- 失心疯
        'whea',            -- 我好饿
        'zrsc',            -- 自然生涨
        'zg',              -- 宰割
        'xj',         -- 献祭
        'yinxuejian',      -- 饮血剑
        'lg',              -- 炼金师
        'sangjin',         -- 赏金猎人,
        'xxg',             -- 食尸鬼
        'dgwd',            -- 帝国卫队
        'yueshayueduo',    -- 越杀越多
        'hkzy',            -- 活力护盾：活力值>1200且为全属性最高时，受伤害有10%概率恢复血量并反弹伤害
       -- 'zhiming',         -- 致命一击：你的火箭弹在造成伤害的时候，有15%的概率翻倍伤害
        'zhaohuan_kongxi', -- 召唤空袭
        'pochen_bawangqiang', -- 破阵霸王枪
        'lidazhuanfei',    -- 力大砖飞
        'xuyiyiquan',      -- 蓄意一拳
        'shuangrenjian',   -- 双刃剑
        'dingjilueshizhe', -- 顶级掠食者
        'emengyingrao',    -- 噩梦萦绕
        'duoduoyishan',    -- 多多益善
        -- T3-B 新卡（战士）
        'xuexijinjie',     -- 学习进阶
        'luoduozhexuemai', -- 掠夺者血脉
        'bujiezhiqu',      -- 不竭之躯
        'juntuanhaoling',  -- 军团号令
        'yinglingwange',   -- 英灵挽歌
        'shoujijigong',    -- 首级记功
        'lianzhanlianjie', -- 连战连捷
        'xiechoubaoku',    -- 血酬宝库
        'yichanzhixingren',-- 遗产执行人
        'zhandibilei',     -- 战地壁垒
        'taitanzhiqu',     -- 泰坦之躯
        'huoshuidongyin',  -- 祸水东引
        'jixieshi',        -- 机械师
        'zhandibuju',      -- 战地补给
        'liansuofanying',  -- 连锁反应
        'faxinri',         -- 发薪日
        'qiushengbenneng', -- 求生本能
        'dgzg',            -- 帝国战歌（T3-B1 补注册）
    },
    other = {         -- 其他类天赋（无法归类到以上三类的天赋）
              'wudi',       -- 隐形斗篷
              'wxs',       -- 维修师
                      'tuks',            -- 吐口水
         'hhc',                                  -- 滑滑虫
          'yanshu',                               -- 鼹鼠
                  'tzzj',      -- 投资专家
        'carxiu',     -- 汽修工
       -- 'shiyou',     -- 石油大亨
        'sansan',     -- 三三合成
        'xueqiu',     -- 雪球
        'tdlx',       -- 团队领袖
        'xly',        -- 新兵训练营
        'pulu',      -- 铺路机
        'dl',         -- 独狼
        'pailei',        -- 工兵
        'hc',        -- 豪车党
        'rich_son',  -- 富二代
        'shit_luck', -- 狗屎运
        'tsxf',      -- 天神下凡
        'chishang',  -- 发钱
        'quanneng',  -- 全能
        'tjjz',      -- 机械装置
        'willdie',    -- 必死无疑
        'fcz',        -- 复仇者
        'zsfs',       -- 忠实粉丝
               -- 皇帝
     
        'dutu',       -- 赌徒
        'chengshuangchengdui', -- 成双成对
        'weilai',     -- 未来战士
        'shencizhishou', -- 神赐之手
        'yuedui_gushou', -- 乐队鼓手
        'lengdongyubaoxianshu', -- 冷冻鱼保鲜术
        'chaoshikongshangdian', -- 超时空商店
        'lanhuangjiaonang', -- 蓝黄胶囊
        'ailunisi', -- 艾露尼斯
        'zhidanbing', -- 掷弹兵
        'guajichengsheng', -- 挂机成圣
        'linghang', -- 领航
    }
}

-- 分类列表决定抽选顺序。图标字典只按 ID 查询，不能反过来当作抽选池。
local icons = {}
local function add_icon(id)
    icons[id] = 'file/png/tianfu/' .. id .. '.png'
end

for _, category in pairs(Data.tianfu_categories) do
    for _, id in ipairs(category) do
        -- 帝国战歌沿用 get_tianfu_icon 的缺省图标。
        if id ~= 'dgzg' then
            add_icon(id)
        end
    end
end

-- 原有图标中未列入职业池的天赋，保留独立查图能力。
local extra_icons = {
    'dafs',
    'fkdda',
    'fkddb',
    'fumo',
    'jgq',
    'jiantazhe',
    'liliangup',
    'ljss',
    'qykj',
    'rlfdz',
    'weiyang',
    'wuqidashi',
    'xunshoushi',
    'zhiming',
    'zhrm',
}
for _, id in ipairs(extra_icons) do
    add_icon(id)
end
Data.tianfu_icons = icons

return Data
