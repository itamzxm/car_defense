-- tianfu_trigger_skills_data.lua

local Data = {}

Data.trigger_skills = {
    ['mijingzhang'] = {
    },
    ['shengguangzhongji'] = {
    },
    ['gongshengti'] = {
    },
    ['yubaobao'] = {
    },
    ['wuqidashi'] = {
    },
    ['jingzhunzhidao'] = {
    },
    ['lianhejuntuan'] = {
    },
    ['jika'] = {
    },
    ['bei_dong_zhao_huan'] = {
        time = 60 * 3
    },
    ['zhiming'] = {
    },
    ['xybg'] = {
    },
    ['yinxuejian'] = {
    },
    ['xuebao'] = {
    },
    ['shoujiao_wuqi'] = {
    },
    ['yfz'] = {
    },
    ['smmf'] = {
    },
    ['tianshi'] = {
    },
    ['tjjz'] = {
        time = 60 * 60 * 3
    },
    ['relife'] = {
        time = 3 * 60 * 60
    },
    ['sxf'] = {
    },
    ['yhw'] = {
        time = 60 * 3
    },
    ['yl'] = {
    },
    ['kxj'] = {
    },
    ['qykj'] = {
    },
    ['xueshu'] = {
    },
    ['baot'] = {
    },
    ['tuks'] = {
    },
    ['willdie'] = {
        time = 60 * 30 * 1
    },
    ['yanshu'] = {
        time = 60 * 10
    },
    ['liliangup'] = {
    },
    ['fcz'] = {
        time = 60 * 60 * 3
    },
    ['jiantazhe'] = {
        time=8
    },
    ['youxia'] = {
    },
    ['xixue'] = {
    },
    ['bpz'] = {
    },
    ['zg'] = {
    },
    ['sgj'] = {
    },
    ['sangjin'] = {
    },
    ['yueshayueduo'] = {
    },
    ['hyll'] = {
    },
    ['dgjx'] = {
    },
    ['shandianwulianbian'] = {
        time = 60 * 3
    },
    ['chengshuangchengdui'] = {
        time = 60*2  
    },
    ['shoucuo_de_shen'] = {
    },
    ['htms'] = {
        time = 60 * 60 * 10,  -- 10分钟冷却
    },
    ['hkzy'] = {
    },
    ['tishenshu'] = {
        time = 60*12  
    },
    ['zhaohuan_kongxi'] = {
        time = 60 * 60 * 5
    },
    ['shouyiren'] = {
    },
    ['dingjilueshizhe'] = {
    },
    ['caijuezhe'] = {
    },
    ['peishentuanyuan'] = {
    },
    ['shencizhishou'] = {
        time = 60*60 * 20  -- 20分钟冷却时间
    },
    ['fengyinjuanzhou'] = {
    },
    ['dijiaojiaotu'] = {
         time = 60*60
    },
    ['wuxingjue'] = {
        time= 30
    },
    ['pochen_bawangqiang'] = {
        time = 60 * 3
    },
    ['shimozhe'] = {
    },
    ['yanmo'] = {
        time = 60 * 2
    },
    ['shuangrenjian'] = {
    },

    ['luoduozhexuemai'] = {
        time = 20 -- 每秒最多掠夺3次（20 tick 冷却）
    },
    ['bujiezhiqu'] = {
    },
    ['juntuanhaoling'] = {
        time = 60 * 60 -- 红图集火冷却60秒
    },
    ['wangzhezhengmu'] = {
    },
    ['yinglingwange'] = {
        time = 60 * 60 * 3 -- 冷却3分钟
    },
    ['shoujijigong'] = {
    },
    ['lianzhanlianjie'] = {
    },
    ['yichanzhixingren'] = {
        time = 60 * 120
    },
    ['huoshuidongyin'] = {
        -- CD 逐档 {12,10,8,7,6} 秒由函数内自门控（this.huoshuidongyin_last）
    },
    ['zhandibilei'] = {
    },
    ['lianjinpeidui'] = {
    },
    ['xuefuwuche'] = {
    },
    ['gongbingcanmou'] = {
        time = 60 * 60 * 10 -- 冷却10分钟
    },
}

return Data
