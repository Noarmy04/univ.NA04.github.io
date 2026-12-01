'use strict';
window.CourseExperience={
  filterCourses(courses,f,schedules){
    const q=(f.query||'').trim().toLowerCase();
    return courses.filter(c=>{
      const meetings=c.meetings||[];
      if(q&&!`${c.title} ${c.professor} ${c.number} ${c.code} ${c.room}`.toLowerCase().includes(q))return false;
      if(f.credits!==''&&String(c.credits)!==f.credits)return false;
      if(f.category&&c.category!==f.category)return false;
      const selected=f.day===''?meetings:meetings.filter(m=>m.day===Number(f.day));
      if((f.day!==''||f.after||f.before||f.free)&&!selected.length)return false;
      if(selected.some(m=>(f.after&&m.start<f.after)||(f.before&&m.end>f.before)))return false;
      return !f.free||!meetings.some(m=>schedules.some(s=>s.day===m.day&&s.start<m.end&&m.start<s.end));
    });
  },
  settings(state,courseId){return (state.lessonSettings||{})[`${state.activeTimetableId}:${courseId}`]||{cancelled:[],makeups:[],lastDate:''};},
  lastDate(offering,period,settings){
    if(!period||!AcademicWeek.matchesTerm(offering,period))return '';
    const start=AcademicWeek.day(period.startsOn),end=AcademicWeek.day(period.endsOn);
    if(start===null||end===null)return '';
    if(settings.lastDate&&settings.lastDate>=period.startsOn&&settings.lastDate<=period.endsOn)return settings.lastDate;
    const dates=[];for(let n=start;n<=end;n++){
      const d=new Date(n*86400000),date=d.toISOString().slice(0,10),day=(d.getUTCDay()+6)%7;
      if(offering.meetings.some(m=>m.day===day)&&!settings.cancelled.includes(date))dates.push(date);
    }
    for(const m of settings.makeups)if(m.date>=period.startsOn&&m.date<=period.endsOn)dates.push(m.date);
    return dates.sort().at(-1)||'';
  },
  finalReviewAvailable(last,period,today){
    return !!period&&AcademicWeek.day(last)!==null&&AcademicWeek.day(today)!==null&&today>=last&&today>=period.startsOn&&today<=period.endsOn;
  },
  meetingsOn(state,date,regular){
    const result=regular.filter(m=>{const s=this.settings(state,m.courseId);return !s.cancelled.includes(date)&&(!s.lastDate||date<=s.lastDate);});
    const ids=state.timetables.find(t=>t.id===state.activeTimetableId)?.courseIds||[];
    for(const c of state.courses.filter(c=>ids.includes(c.id))){const s=this.settings(state,c.id);for(const m of s.makeups)if(m.date===date&&(!s.lastDate||date<=s.lastDate))result.push({...m,courseId:c.id,timetableId:state.activeTimetableId,day:(new Date(date+'T12:00:00').getDay()+6)%7,makeup:true});}
    return result.sort((a,b)=>a.start.localeCompare(b.start));
  }
};
