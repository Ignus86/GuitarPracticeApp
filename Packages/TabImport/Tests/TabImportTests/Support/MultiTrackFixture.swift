/// A full-band GPIF: piano on two staves with MIDI-only notes, drums with articulation notes,
/// bass (4 strings) and guitar. Bar 1: 3/4, repeat x3, endings 2+3, triplet feel.
/// Bar 2: no <Time> (inherits 3/4), guitar bar is a simile mark of bar 1.
enum MultiTrackFixture {
    static let gpif = """
    <GPIF>
      <Score><Title>Band</Title></Score>
      <MasterTrack><Automations>
        <Automation><Type>Tempo</Type><Bar>0</Bar><Position>0</Position><Value>60 3</Value></Automation>
        <Automation><Type>Tempo</Type><Bar>1</Bar><Position>0</Position><Value>50 4</Value></Automation>
        <Automation><Type>Tempo</Type><Bar>1</Bar><Position>0.5</Position><Value>40 5</Value></Automation>
      </Automations></MasterTrack>
      <Tracks>
        <Track id="0"><Name>Piano</Name><InstrumentSet><Type>grandPiano</Type></InstrumentSet><Staves><Staff/><Staff/></Staves></Track>
        <Track id="1"><Name>Drums</Name><InstrumentSet><Type>drumKit</Type></InstrumentSet><Staves><Staff/></Staves></Track>
        <Track id="2"><Name>Bass</Name><InstrumentSet><Type>electricBass</Type></InstrumentSet>
          <Staves><Staff><Properties><Property name="Tuning"><Pitches>28 33 38 43</Pitches></Property></Properties></Staff></Staves></Track>
        <Track id="3"><Name>Gtr</Name><InstrumentSet><Type>electricGuitar</Type></InstrumentSet>
          <Staves><Staff><Properties><Property name="Tuning"><Pitches>40 45 50 55 59 64</Pitches></Property></Properties></Staff></Staves></Track>
      </Tracks>
      <MasterBars>
        <MasterBar><Time>3/4</Time><Repeat start="true" end="true" count="3"/><AlternateEndings>2 3</AlternateEndings><TripletFeel>Triplet8th</TripletFeel><Bars>0 1 2 3 4</Bars></MasterBar>
        <MasterBar><Bars>0 1 2 3 5</Bars></MasterBar>
      </MasterBars>
      <Bars>
        <Bar id="0"><Voices>0 -1 -1 -1</Voices></Bar>
        <Bar id="1"><Voices>0 -1 -1 -1</Voices></Bar>
        <Bar id="2"><Voices>1 -1 -1 -1</Voices></Bar>
        <Bar id="3"><Voices>2 -1 -1 -1</Voices></Bar>
        <Bar id="4"><Voices>2 -1 -1 -1</Voices></Bar>
        <Bar id="5"><SimileMark>Simple</SimileMark><Voices>-1 -1 -1 -1</Voices></Bar>
      </Bars>
      <Voices>
        <Voice id="0"><Beats>0</Beats></Voice>
        <Voice id="1"><Beats>1</Beats></Voice>
        <Voice id="2"><Beats>2</Beats></Voice>
      </Voices>
      <Beats>
        <Beat id="0"><Rhythm ref="0"/><Notes>0</Notes></Beat>
        <Beat id="1"><Rhythm ref="0"/><Notes>1</Notes></Beat>
        <Beat id="2"><Rhythm ref="0"/><Notes>2</Notes></Beat>
      </Beats>
      <Notes>
        <Note id="0"><Properties><Property name="Midi"><Number>60</Number></Property></Properties></Note>
        <Note id="1"><InstrumentArticulation>3</InstrumentArticulation><Properties><Property name="Midi"><Number>38</Number></Property></Properties></Note>
        <Note id="2"><Properties><Property name="String"><String>1</String></Property><Property name="Fret"><Fret>3</Fret></Property></Properties></Note>
      </Notes>
      <Rhythms><Rhythm id="0"><NoteValue>Half</NoteValue><AugmentationDot count="1"/></Rhythm></Rhythms>
    </GPIF>
    """
}
